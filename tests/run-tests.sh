#!/bin/bash
# shellcheck disable=SC2015,SC2231,SC2012,SC2016  # "check && ok || bad" is the test idiom; php/python code is single-quoted on purpose
# run-tests.sh - offline checks; touches no NAS, no serial port and no hardware.
# Checks: every script parses, PHP lints, the .plg is well-formed XML, its version/md5 match the
# package in packages/, its URLs point at this repository, and tools/hwlog-report.py runs on a sample log
# (made-up values).
set -euo pipefail
HERE=$(cd "$(dirname "$0")/.." && pwd)
NAME=asustor-hardware
PLG=$HERE/$NAME.plg
fail=0; ok() { echo "ok   $*"; }; bad() { echo "FAIL $*"; fail=1; }

for f in "$HERE"/src/etc/rc.d/rc.$NAME "$HERE"/src/usr/local/bin/asustor-* "$HERE"/build.sh "$0" "$HERE"/tests/test-leds.sh "$HERE"/tests/migrate-test.sh; do
  bash -n "$f" && ok "bash -n $(basename "$f")" || bad "bash -n $f"
done
if command -v php >/dev/null; then
  for f in "$HERE"/src/usr/local/emhttp/plugins/$NAME/*.page "$HERE"/src/usr/local/emhttp/plugins/$NAME/include/*.php; do
    php -l "$f" >/dev/null 2>&1 && ok "php -l $(basename "$f")" || bad "php -l $f"
  done
else echo "skip php -l (php not installed)"; fi

python3 -c 'import sys,xml.dom.minidom as m; m.parse(sys.argv[1])' "$PLG" && ok "plg is well-formed XML" || bad "plg XML"
VER=$(sed -n 's/^ *<!ENTITY version *"\([^"]*\)">.*/\1/p' "$PLG")
MD5=$(sed -n 's/^ *<!ENTITY md5 *"\([^"]*\)">.*/\1/p' "$PLG")
[[ $VER =~ ^[0-9]{4}\.[0-9]{2}\.[0-9]{2}[a-z]?$ ]] && ok "version $VER (YYYY.MM.DD[a-z])" || bad "version format $VER"
PKG=$HERE/packages/$NAME-$VER-x86_64-1.txz
if [ -f "$PKG" ]; then
  [ "$(md5sum <"$PKG" | cut -d' ' -f1)" = "$MD5" ] && ok "package md5 matches the .plg" || bad "package md5 != .plg &md5;"
  [ "$(cut -d' ' -f1 "$PKG.md5")" = "$MD5" ] && ok ".md5 file matches" || bad ".md5 file"
else bad "missing $PKG (run ./build.sh)"; fi
grep -q '<!ENTITY gitURL *"https://raw.githubusercontent.com/luuvasara/unraid-asustor-hardware/main">' "$PLG" && ok "gitURL" || bad "gitURL"
grep -q 'pluginURL="&pluginURL;"' "$PLG" && ok "pluginURL attribute" || bad "pluginURL attribute"
grep -q '<URL>&pkgURL;</URL>' "$PLG" && grep -q '<MD5>&md5;</MD5>' "$PLG" && ok "payload URL + MD5" || bad "payload URL/MD5"
[ "$(ls "$HERE"/packages/*.txz 2>/dev/null | wc -l)" -le 2 ] && ok "packages/ holds the current and the previous package at most" || bad "packages/ holds more than the current and the previous package"
# About tab and the boot trap: the pre-install cleanup compares with &version; and keeps the current txz
grep -q 'case $f in \*/&name;-&version;-x86_64-1.txz) ;;' "$PLG" && ok "pre-install keeps the current version's txz" || bad "pre-install cleanup does not keep the current txz"
grep -q 'kit/install-notes.sh "&version;"' "$PLG" && ok "post-install prints the changes box" || bad "post-install does not call install-notes.sh"
[ "$(sed -n '/^<CHANGES>/{n;p;q}' "$PLG")" = "###$VER" ] && ok "first <CHANGES> entry is $VER" || bad "first <CHANGES> entry is not $VER"
[ -s "$HERE/icon.png" ] && grep -q '/main/icon.png<' "$HERE/plugins/$NAME.xml" && grep -q "<MinVer>$(sed -n 's/^.*min=\"\([^\"]*\)\".*/\1/p' "$PLG" | head -1)</MinVer>" "$HERE/plugins/$NAME.xml" && ok "icon and Community Applications template (MinVer = .plg min)" || bad "icon or template"
LIST=$(tar -tJf "$PKG")   # not piped into grep -q: with pipefail its early exit can fail the pipeline
grep -q "plugins/$NAME/AsustorHardwareAbout.page" <<<"$LIST" && ok "package holds the About page" || bad "package has no About page"

# hwlog-report.py on a two-row sample (format: docs/hwlog-format.md)
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
H=$(sed -n 's/^HEADER="\([^"]*\)".*/\1/p' "$HERE"/src/usr/local/bin/asustor-hwmon | head -1)
if [ -n "$H" ]; then
  { echo "$H"
    echo "1767225600,133,1694,51,53,2800000,0,51,CPU,nvme0=40;nvme1=44,parity=35;disk1=34;flash=*,2"
    echo "1767225610,200,2257,60,62,2800000,0,58,Disk,nvme0=41;nvme1=58,parity=36;disk1=*;flash=*,9"
  } >"$W/hwlog-2026-01-01.csv"
  if python3 -I "$HERE"/tools/hwlog-report.py "$W/hwlog-2026-01-01.csv" >"$W/out" 2>&1; then ok "hwlog-report.py runs on a sample day file"; else bad "hwlog-report.py: $(tail -3 "$W/out")"; fi
else echo "skip hwlog-report.py (no HEADER= in asustor-hwmon)"; fi

# asustor-hwmon log-dir hardening (fake sysroot, ASUSTOR_TEST_FN hook): planted or raced-in symlinks (day file, events
# file, hwlog dir, asustor-hardware dir) are never written through, process names from /proc are reduced to [A-Za-z0-9._-]
HWMON=$HERE/src/usr/local/bin/asustor-hwmon
mksr() {   # mksr <dir>: fake sysroot with an it87 hwmon chip and one buffered sample row
  mkdir -p "$1/sys/class/hwmon/hwmon0" "$1/var/local/emhttp/plugins/asustor-hardware" "$1/var/run" "$1/mnt/user/appdata/asustor-hardware"
  echo it8625 >"$1/sys/class/hwmon/hwmon0/name"
  echo "1767225600,133,1694,51,53,2800000,0,51,CPU,,,2" >"$1/var/local/emhttp/plugins/asustor-hardware/hwlog-buffer.csv"
}
TODAY=$(date +%F)
flush() { local rc=0; ASUSTOR_SYSROOT=$1 ASUSTOR_TEST_FN=flush_buffer ASUSTOR_TEST_BEFORE_WRITE=${2:-} bash "$HWMON" 2>/dev/null || rc=$?; return $rc; }
BUF() { cat "$1/var/local/emhttp/plugins/asustor-hardware/hwlog-buffer.csv"; }
SR=$W/sr1; mksr "$SR"; L=$SR/mnt/user/appdata/asustor-hardware/hwlog; mkdir -p "$L"; echo victim >"$W/victim1"
ln -s "$W/victim1" "$L/hwlog-$TODAY.csv"
rc1=0; flush "$SR" || rc1=$?; [ $rc1 -ne 0 ] && [ "$(cat "$W/victim1")" = victim ] && grep -q 'WARNING: .*hwlog-'"$TODAY"'.csv is a symlink' "$SR/var/local/emhttp/plugins/asustor-hardware/action.log" && [ -n "$(BUF "$SR")" ] \
  && ok "hwmon: planted symlink day file is not followed (warned, rows kept buffered)" || bad "hwmon followed a planted hwlog symlink"
SR=$W/sr2; mksr "$SR"; L=$SR/mnt/user/appdata/asustor-hardware/hwlog; mkdir -p "$L"; echo victim >"$W/victim2"
ln -s "$W/victim2" "$L/pwm-events-$TODAY.log"; echo "1767225600 PWM 133 -> 200" >"$SR/var/local/emhttp/plugins/asustor-hardware/pwm-events.buffer"
flush "$SR"; [ "$(cat "$W/victim2")" = victim ] && [ -f "$L/hwlog-$TODAY.csv" ] && [ ! -L "$L/hwlog-$TODAY.csv" ] \
  && ok "hwmon: planted symlink events file is not followed, day file still written" || bad "hwmon: pwm-events symlink / day file"
SR=$W/sr3; mksr "$SR"; mkdir -p "$W/elsewhere3"; ln -s "$W/elsewhere3" "$SR/mnt/user/appdata/asustor-hardware/hwlog"
! flush "$SR" && [ -z "$(ls -A "$W/elsewhere3")" ] && ok "hwmon: symlinked log dir is refused" || bad "hwmon wrote through a symlinked log dir"
SR=$W/sr5; mksr "$SR"; rmdir "$SR/mnt/user/appdata/asustor-hardware"; mkdir -p "$W/elsewhere5/hwlog"; ln -s "$W/elsewhere5" "$SR/mnt/user/appdata/asustor-hardware"
! flush "$SR" && [ -z "$(ls -A "$W/elsewhere5/hwlog")" ] && ok "hwmon: symlinked asustor-hardware parent dir is refused" || bad "hwmon wrote through a symlinked parent dir"
SR=$W/sr6; mksr "$SR"; L=$SR/mnt/user/appdata/asustor-hardware/hwlog
flush "$SR" && [ "$(stat -c %a "$L")" = 755 ] && head -1 "$L/hwlog-$TODAY.csv" | grep -q '^ts,pwm,' && [ -z "$(BUF "$SR")" ] \
  && ok "hwmon: new log dir created 755, day file starts with the header, buffer flushed" || bad "hwmon: fresh log dir / header / buffer"
SR=$W/sr7; mksr "$SR"; L=$SR/mnt/user/appdata/asustor-hardware/hwlog; mkdir -p "$L"; echo old >"$L/hwlog-$TODAY.csv"; echo victim >"$W/victim7"
! flush "$SR" "rm -f '$L/hwlog-$TODAY.csv'; ln -s '$W/victim7' '$L/hwlog-$TODAY.csv'" && [ "$(cat "$W/victim7")" = victim ] \
  && ok "hwmon: day file swapped to a symlink between check and write is not followed" || bad "hwmon: race on the day file followed the symlink"
SR=$W/sr8; mksr "$SR"; L=$SR/mnt/user/appdata/asustor-hardware/hwlog; mkdir -p "$L" "$W/elsewhere8"
! flush "$SR" "mv '$L' '$L.old'; ln -s '$W/elsewhere8' '$L'" && [ -z "$(ls -A "$W/elsewhere8")" ] \
  && ok "hwmon: log dir swapped to a symlink between check and write is refused" || bad "hwmon: race on the log dir followed the symlink"
# Unraid 6.12+ exclusive share: shfs exposes /mnt/user/appdata as a symlink to /mnt/<pool>/appdata. Accepted only when the
# target is exactly that form and shares.ini says appdata is exclusive on that pool; everything below it stays O_NOFOLLOW.
mkexcl() {   # mkexcl <sysroot> <pool> <shares.ini exclusive> <shares.ini cachePool>: appdata as an exclusive-share symlink
  rm -rf "$1/mnt/user/appdata"; mkdir -p "$1/mnt/$2/appdata"; ln -s "$1/mnt/$2/appdata" "$1/mnt/user/appdata"
  printf '["appdata"]\nname="appdata"\nuseCache="only"\ncachePool="%s"\nexclusive="%s"\n' "$4" "$3" >"$1/var/local/emhttp/shares.ini"
}
STJ() { cat "$1/var/local/emhttp/plugins/asustor-hardware/hwlog-status.json"; }
SR=$W/sr11; mksr "$SR"; mkexcl "$SR" cache yes cache; L=$SR/mnt/cache/appdata/asustor-hardware/hwlog
flush "$SR" && [ -f "$L/hwlog-$TODAY.csv" ] && [ "$(stat -c %a "$L")" = 755 ] && [ -z "$(BUF "$SR")" ] && STJ "$SR" | grep -q '"last_error":""' \
  && ok "hwmon: exclusive-share appdata symlink (-> /mnt/<pool>/appdata, exclusive in shares.ini) is written through" || bad "hwmon: exclusive-share appdata refused"
SR=$W/sr11r; mksr "$SR"; mkexcl "$SR" cache yes cache; rm "$SR/mnt/user/appdata"; ln -s ../cache/appdata "$SR/mnt/user/appdata"; L=$SR/mnt/cache/appdata/asustor-hardware/hwlog
flush "$SR" && [ -f "$L/hwlog-$TODAY.csv" ] && [ -z "$(BUF "$SR")" ] && STJ "$SR" | grep -q '"last_error":""' \
  && ok "hwmon: exclusive-share symlink in shfs's relative form (-> ../cache/appdata, as on 7.3.4) is written through" || bad "hwmon: relative exclusive-share symlink refused"
SR=$W/sr11e; mksr "$SR"; mkexcl "$SR" cache yes cache; rm "$SR/mnt/user/appdata"; mkdir -p "$SR/mnt/user/x"; ln -s ../../appdata "$SR/mnt/user/appdata"
! flush "$SR" && ok "hwmon: a relative appdata symlink that is not ../<pool>/appdata is refused" || bad "hwmon: accepted a relative appdata symlink outside /mnt/<pool>"
SR=$W/sr12; mksr "$SR"; mkexcl "$SR" cache no cache
rc=0; flush "$SR" || rc=$?; [ $rc -ne 0 ] && [ -z "$(ls -A "$SR/mnt/cache/appdata")" ] && [ -n "$(BUF "$SR")" ] && STJ "$SR" | grep -q 'not Unraid.s exclusive share' \
  && ok "hwmon: appdata symlink is refused when shares.ini does not say exclusive" || bad "hwmon: wrote through a non-exclusive appdata symlink"
SR=$W/sr13; mksr "$SR"; mkexcl "$SR" cache yes other
! flush "$SR" && [ -z "$(ls -A "$SR/mnt/cache/appdata")" ] && ok "hwmon: appdata symlink to a pool other than shares.ini's is refused" || bad "hwmon: wrote through a symlink to the wrong pool"
SR=$W/sr14; mksr "$SR"; mkexcl "$SR" cache yes cache; mkdir -p "$W/elsewhere14"; rm "$SR/mnt/user/appdata"; ln -s "$W/elsewhere14" "$SR/mnt/user/appdata"
! flush "$SR" && [ -z "$(ls -A "$W/elsewhere14")" ] && ok "hwmon: appdata symlink to anywhere else is refused" || bad "hwmon: wrote through an appdata symlink to elsewhere"
SR=$W/sr15; mksr "$SR"; mkexcl "$SR" user0 yes user0
! flush "$SR" && ok "hwmon: appdata symlink to /mnt/user0/appdata is refused" || bad "hwmon: accepted /mnt/user0 as a pool"
SR=$W/sr16; mksr "$SR"; mkexcl "$SR" cache yes cache; mkdir -p "$W/elsewhere16/hwlog"; ln -s "$W/elsewhere16" "$SR/mnt/cache/appdata/asustor-hardware"
! flush "$SR" && [ -z "$(ls -A "$W/elsewhere16/hwlog")" ] && ok "hwmon: exclusive share, planted symlink at asustor-hardware is still refused" || bad "hwmon: exclusive share followed a symlinked asustor-hardware"
SR=$W/sr17; mksr "$SR"; mkexcl "$SR" cache yes cache; mkdir -p "$SR/mnt/cache/appdata/asustor-hardware" "$W/elsewhere17"; ln -s "$W/elsewhere17" "$SR/mnt/cache/appdata/asustor-hardware/hwlog"
! flush "$SR" && [ -z "$(ls -A "$W/elsewhere17")" ] && ok "hwmon: exclusive share, planted symlink at hwlog is still refused" || bad "hwmon: exclusive share followed a symlinked hwlog dir"
SR=$W/sr18; mksr "$SR"; mkexcl "$SR" cache yes cache; L=$SR/mnt/cache/appdata/asustor-hardware/hwlog; mkdir -p "$L"; echo victim >"$W/victim18"; ln -s "$W/victim18" "$L/hwlog-$TODAY.csv"
! flush "$SR" && [ "$(cat "$W/victim18")" = victim ] && ok "hwmon: exclusive share, planted symlink day file is still not followed" || bad "hwmon: exclusive share followed a symlinked day file"
SR=$W/sr19; mksr "$SR"; mkexcl "$SR" cache yes cache; mv "$SR/mnt/cache" "$W/realpool19"; ln -s "$W/realpool19" "$SR/mnt/cache"
! flush "$SR" && [ -z "$(ls -A "$W/realpool19/appdata")" ] && ok "hwmon: exclusive share whose /mnt/<pool> is itself a symlink is refused" || bad "hwmon: followed a symlinked /mnt/<pool>"
# a FIFO under the day file's name: refused at once (the open used to wait for a reader, with the daemon's lock held)
SR=$W/sr20; mksr "$SR"; L=$SR/mnt/user/appdata/asustor-hardware/hwlog; mkdir -p "$L"; mkfifo "$L/hwlog-$TODAY.csv"
rc20=0; ASUSTOR_SYSROOT=$SR ASUSTOR_TEST_FN=flush_buffer timeout 10 bash "$HWMON" 2>/dev/null || rc20=$?
[ $rc20 -ne 0 ] && [ $rc20 -ne 124 ] && grep -q 'WARNING: .*hwlog-'"$TODAY"'.csv is a symlink, is not a regular file or cannot be opened' "$SR/var/local/emhttp/plugins/asustor-hardware/action.log" && [ -n "$(BUF "$SR")" ] \
  && ok "hwmon: a FIFO as day file is refused at once (warned, rows kept buffered)" || bad "hwmon: FIFO as day file: exit $rc20 (124 = the flush hung)"
SR=$W/sr20r; mksr "$SR"; L=$SR/mnt/user/appdata/asustor-hardware/hwlog; mkdir -p "$L"; mkfifo "$L/hwlog-$TODAY.csv"; exec 5<>"$L/hwlog-$TODAY.csv"
rc20=0; ASUSTOR_SYSROOT=$SR ASUSTOR_TEST_FN=flush_buffer timeout 10 bash "$HWMON" 2>/dev/null || rc20=$?
got20=""; read -r -t 0.5 -u 5 got20 || true; exec 5>&-
[ $rc20 -ne 0 ] && [ $rc20 -ne 124 ] && [ -z "$got20" ] && [ -n "$(BUF "$SR")" ] \
  && ok "hwmon: a FIFO with a reader as day file gets no rows (rows kept buffered)" || bad "hwmon: FIFO with a reader as day file: exit $rc20, it received '${got20:0:40}'"
# a write that ends short (full pool; here a file size limit of 1024 bytes) leaves nothing behind: the retry sends the
# whole batch again, so a part left in the file would give a cut row and repeated rows
SR=$W/sr21; mksr "$SR"; L=$SR/mnt/user/appdata/asustor-hardware/hwlog; mkdir -p "$L"; F21=$L/hwlog-$TODAY.csv
row21="1767225000,133,1694,51,53,2800000,0,51,CPU,,,2"; echo "$H" >"$F21"
while [ $(( $(stat -c %s "$F21") + ${#row21} + 1 )) -le 1000 ]; do echo "$row21" >>"$F21"; done; cp "$F21" "$W/before21"
for i in 1 2 3; do echo "17672256${i}0,133,1694,51,53,2800000,0,51,CPU,,,2"; done >"$SR/var/local/emhttp/plugins/asustor-hardware/hwlog-buffer.csv"; BUF "$SR" >"$W/rows21"
short() { local rc=0; ( ulimit -f 1; ASUSTOR_SYSROOT=$1 ASUSTOR_TEST_FN=flush_buffer ASUSTOR_TEST_TRUNCATE_FAILS=${2:-} bash "$HWMON" 2>/dev/null ) || rc=$?; return $rc; }
rc21=0; short "$SR" || rc21=$?
[ $rc21 -ne 0 ] && cmp -s "$F21" "$W/before21" && [ "$(BUF "$SR")" = "$(cat "$W/rows21")" ] \
  && ok "hwmon: a short write is taken back (day file as before, rows kept buffered)" || bad "hwmon: short write: exit $rc21, day file has $(( $(stat -c %s "$F21") - $(stat -c %s "$W/before21") )) bytes of a batch that will be sent again"
flush "$SR" && cat "$W/before21" "$W/rows21" | cmp -s - "$F21" && [ -z "$(BUF "$SR")" ] \
  && ok "hwmon: the retry then appends every row once" || bad "hwmon: after the retry: $(grep -c . "$F21") lines, $(awk -F, 'NF != 12' "$F21" | grep -c .) not 12 fields, $(sort "$F21" | uniq -d | grep -vc '^1767225000') repeated"
SR=$W/sr22; mksr "$SR"; L=$SR/mnt/user/appdata/asustor-hardware/hwlog; mkdir -p "$L"; F22=$L/hwlog-$TODAY.csv
for i in $(seq 10 39); do echo "17672256$i,133,1694,51,53,2800000,0,51,CPU,,,2"; done >"$SR/var/local/emhttp/plugins/asustor-hardware/hwlog-buffer.csv"
rc22=0; short "$SR" || rc22=$?
[ $rc22 -ne 0 ] && [ ! -e "$F22" ] && flush "$SR" && [ "$(head -1 "$F22")" = "$H" ] && [ "$(grep -c . "$F22")" = 31 ] \
  && ok "hwmon: a short write to a new day file leaves no file without header" || bad "hwmon: short write to a new day file: exit $rc22, first line then '$(head -c 30 "$F22" 2>/dev/null)'"
SR=$W/sr23; mksr "$SR"; L=$SR/mnt/user/appdata/asustor-hardware/hwlog; mkdir -p "$L"; cp "$W/before21" "$L/hwlog-$TODAY.csv"; cp "$W/rows21" "$SR/var/local/emhttp/plugins/asustor-hardware/hwlog-buffer.csv"
rc23=0; short "$SR" 1 || rc23=$?
[ $rc23 -ne 0 ] && grep -q 'WARNING: append to .*hwlog-'"$TODAY"'.csv ended short and the part written could not be removed' "$SR/var/local/emhttp/plugins/asustor-hardware/action.log" && grep -q '(code 7)' "$SR/var/local/emhttp/plugins/asustor-hardware/hwlog-status.json" \
  && ok "hwmon: a short write that cannot be taken back is reported as such (warning, status code 7)" || bad "hwmon: failed roll-back not reported: exit $rc23, $(tail -1 "$SR/var/local/emhttp/plugins/asustor-hardware/action.log" 2>/dev/null)"
# the monitor itself in a fake root (10 s between samples): the fan chip comes back under another hwmon number
SR=$W/sr24; mksr "$SR"; echo 133 >"$SR/sys/class/hwmon/hwmon0/pwm1"; echo 1694 >"$SR/sys/class/hwmon/hwmon0/fan1_input"
B24=$SR/var/local/emhttp/plugins/asustor-hardware/hwlog-buffer.csv; : >"$B24"
ASUSTOR_SYSROOT=$SR ASUSTOR_KVER=test bash "$HWMON" 2>"$W/hw24.err" & hp=$!
for i in $(seq 100); do [ -s "$B24" ] && break; sleep 0.1; done
mv "$SR/sys/class/hwmon/hwmon0" "$SR/sys/class/hwmon/hwmon1"
for i in $(seq 150); do [ "$(grep -c . "$B24")" -ge 2 ] && break; sleep 0.1; done
rows24=$(cat "$B24"); kill $hp; wait $hp || true      # read before the TERM: on its way out the daemon moves the rows to the day file
[ "$(sed -n 1p <<<"$rows24" | cut -d, -f2,3)" = 133,1694 ] && [ "$(sed -n 2p <<<"$rows24" | cut -d, -f2,3)" = 133,1694 ] && grep -q 'fan sensor chip is now .*/hwmon1 (was .*/hwmon0)' "$SR/var/local/emhttp/plugins/asustor-hardware/action.log" \
  && ok "hwmon: fan chip under a new hwmon number is found again (next sample has PWM and RPM)" || bad "hwmon: after the chip moved the sample reads PWM,RPM '$(sed -n 2p <<<"$rows24" | cut -d, -f2,3)' (first sample '$(sed -n 1p <<<"$rows24" | cut -d, -f2,3)')"
# the chart row: a stopped fan is 0, a missing reading is an empty field, the sixth field marks the form (docs/hwlog-format.md)
for c in 0:0 none:; do
  SR=$W/sr25${c%%:*}; mksr "$SR"; echo 133 >"$SR/sys/class/hwmon/hwmon0/pwm1"; [ "${c%%:*}" = none ] || echo "${c%%:*}" >"$SR/sys/class/hwmon/hwmon0/fan1_input"
  H25=$SR/var/local/emhttp/plugins/asustor-hardware/hwmon-history.csv
  ASUSTOR_SYSROOT=$SR ASUSTOR_KVER=test bash "$HWMON" 2>/dev/null & hp=$!
  for i in $(seq 100); do [ -s "$H25" ] && break; sleep 0.1; done
  kill $hp; wait $hp || true
  grep -qxE "[0-9]+,133,[0-9]+,[0-9]+,${c#*:},2" "$H25" && ok "hwmon: chart row with fan1_input ${c%%:*} ends in '${c#*:},2'" || bad "hwmon: chart row with fan1_input ${c%%:*}: '$(cat "$H25" 2>&1)'"
done
prune() { local rc=0; ASUSTOR_SYSROOT=$1 ASUSTOR_TEST_FN=prune_logdir bash "$HWMON" 2>/dev/null || rc=$?; return $rc; }
SR=$W/sr9; mksr "$SR"; L=$SR/mnt/user/appdata/asustor-hardware/hwlog; mkdir -p "$L"
for f in hwlog-2020-01-01.csv pwm-events-2020-01-01.log notours-2020-01-01.csv hwlog-$TODAY.csv; do echo x >"$L/$f"; done
echo victim >"$W/victim9"; touch -d '2020-01-02' "$W/victim9"; ln -s "$W/victim9" "$L/hwlog-2020-01-02.csv"
touch -d '2020-01-02' "$L/hwlog-2020-01-01.csv" "$L/pwm-events-2020-01-01.log" "$L/notours-2020-01-01.csv"; touch -h -d '2020-01-02' "$L/hwlog-2020-01-02.csv"
prune "$SR" && [ ! -e "$L/hwlog-2020-01-01.csv" ] && [ ! -e "$L/pwm-events-2020-01-01.log" ] && [ -f "$L/notours-2020-01-01.csv" ] \
  && [ -f "$L/hwlog-$TODAY.csv" ] && [ -L "$L/hwlog-2020-01-02.csv" ] && [ "$(cat "$W/victim9")" = victim ] \
  && ok "hwmon: retention removes only old regular files with our names (symlink, other names, today kept)" || bad "hwmon: retention"
SR=$W/sr10; mksr "$SR"; mkdir -p "$W/decoy10"; for f in hwlog-2020-01-01.csv pwm-events-2020-01-01.log; do echo keep >"$W/decoy10/$f"; touch -d '2020-01-02' "$W/decoy10/$f"; done
ln -s "$W/decoy10" "$SR/mnt/user/appdata/asustor-hardware/hwlog"
! prune "$SR" && [ "$(ls "$W/decoy10" | wc -l)" = 2 ] && ok "hwmon: retention refuses a log dir swapped to a symlink (decoy untouched)" || bad "hwmon: retention followed a symlinked log dir"
SR=$W/sr4; mksr "$SR"; mkdir -p "$SR/proc/4242"
printf '4242 (ev il;$(id)`x) S 1 1 1 0 -1 0 0 0 0 0 7 3 0 0 20 0 1 0 100 0 0\n' >"$SR/proc/4242/stat"; printf 'read_bytes: 0\nwrite_bytes: 0\n' >"$SR/proc/4242/io"
ASUSTOR_SYSROOT=$SR ASUSTOR_TEST_FN=snapshot_procs bash "$HWMON" 2>/dev/null || true
S0=$SR/var/local/emhttp/plugins/asustor-hardware/procsnap/0
[ -f "$S0" ] && awk '$1 == 4242 && $2 ~ /^[A-Za-z0-9._-]+$/ {f=1} END {exit !f}' "$S0" \
  && ok "hwmon: process names sanitised ($(awk '$1 == 4242 {print $2}' "$S0"))" || bad "hwmon: process name not sanitised"

# render harness (tests/harness/): fixtures build and hold only made-up values, router lints, shot script parses
if python3 -I "$HERE"/tests/harness/mkfixture.py "$W/fx" >/dev/null; then
  ok "harness mkfixture.py builds fixtures"
  python3 -I - "$W/fx" <<'PY' && ok "harness fixtures parse, documentation-range addresses only" || bad "harness fixtures"
import json, re, sys, pathlib
d = pathlib.Path(sys.argv[1])
st = json.loads((d / "status.json").read_text()); hist = json.loads((d / "history.json").read_text())
assert st["hw"]["pwm"] == hist[-1]["pwm"] and len(hist) == 360
text = "".join(p.read_text() for p in d.glob("*.json"))
ips = set(re.findall(r"\b\d{1,3}(?:\.\d{1,3}){3}\b", text))
assert ips <= {"192.0.2.10"}, ips
PY
else bad "harness mkfixture.py"; fi
bash -n "$HERE"/tests/mkserver.sh && bash -n "$HERE"/tests/render-test.sh && ok "bash -n mkserver.sh render-test.sh" || bad "bash -n mkserver/render-test"
if command -v node >/dev/null; then for f in "$HERE"/src/usr/local/emhttp/plugins/$NAME/js/*.js; do node --check "$f" && ok "node --check $(basename "$f")" || bad "node --check $f"; done; fi
# a failed request is shown next to the control that sent it, and no success step runs for it
if command -v node >/dev/null; then if out=$(node "$HERE/tests/js-failure-test.js" 2>&1); then ok "js failure handling: $(grep -c '^ok' <<<"$out") checks"; else bad "js failure handling:"; grep -v '^ok' <<<"$out"; fi; fi
# the History tab tells a stopped fan from a missing reading, and still reads the rows of older versions
if out=$(bash "$HERE/tests/fcp-source-test.sh" 2>&1); then ok "hardware log: FanCtrl Plus source, $(grep -c '^ok' <<<"$out") checks"; else bad "FanCtrl Plus source:"; grep -v '^ok' <<<"$out"; fi
if out=$(bash "$HERE/tests/history-test.sh" 2>&1); then ok "history: fan at 0 and no reading, $(grep -c '^ok' <<<"$out") checks"; else bad "history endpoint:"; grep -v '^ok' <<<"$out"; fi
# the report says when its collector failed or timed out
if out=$(bash "$HERE/tests/report-status-test.sh" 2>&1); then ok "report: collector exit status, $(grep -c '^ok' <<<"$out") checks"; else bad "report collector exit status:"; grep -v '^ok' <<<"$out"; fi
bash -n "$HERE"/src/usr/local/emhttp/plugins/$NAME/scripts/ac-report && ok "bash -n ac-report" || bad "bash -n ac-report"
# the issue form and the page agree on where a downloaded report goes: a text box with "render" takes no attachments, so
# the form has an upload field and the page's note names it by its label
if python3 -I - "$HERE/.github/ISSUE_TEMPLATE/hardware-report.yml" "$HERE/src/usr/local/emhttp/plugins/$NAME/js/ac-report.js" <<'PY'
import re, sys
form = open(sys.argv[1]).read(); js = open(sys.argv[2]).read()
els = re.split(r"(?m)^  - type: ", form)[1:]
key = lambda e, k: (re.search(r"(?m)^ +%s: (.*)$" % k, e) or [None, ""])[1].strip().strip('"')
ups = [e for e in els if e.startswith("upload")]
assert len(ups) == 1 and ".txt" in key(ups[0], "accept"), "the form has no upload field that takes .txt"
label = key(ups[0], "label"); assert label, "upload field without label"
for e in els:
    if e.startswith("textarea") and key(e, "render"):
        d = key(e, "description")
        assert not re.search(r"attach[^.]*\bhere\b", d), "a text box with render asks for an attachment: " + d
        assert '"%s"' % label in d, "the report box does not point to the upload field: " + d
note = re.search(r"var note = (.*);", js)[1]
assert '"%s"' % label in note and "drag it into this box" not in note, "the page's note does not name the upload field: " + note
PY
then ok "issue form: a downloaded report goes into the upload field, form and page say the same"; else bad "issue form and page note disagree on where the report file goes"; fi
# the collector is read-only: no drive command, no write
if grep -v '^#' "$HERE"/src/usr/local/emhttp/plugins/$NAME/scripts/ac-report | grep -nE '\b(smartctl|hdparm|sg_[a-z]+|dd|setpci|tee|mknod)\b|>>? *"?[$/]' | grep -v '/dev/null'; then bad "ac-report: a command that could touch a device or write"; else ok "ac-report: no device command, no write"; fi
# the page pieces: tabs in the sibling order, the Main page labels, the AS6706T profile from the kit
for t in AsustorHardwareOverview:1 AsustorHardwareLcd:2 AsustorHardwareLeds:3 AsustorHardwareHistory:4 AsustorHardwareHardware:5 AsustorHardwareReport:6; do
  grep -q "^Menu=\"AsustorHardware:${t#*:}\"" "$HERE/src/usr/local/emhttp/plugins/$NAME/${t%%:*}.page" && ok "tab ${t%%:*} at ${t#*:}" || bad "tab order ${t%%:*}"
done
grep -q "plugins/$NAME/AsustorHardwareBadges.page" <<<"$LIST" && grep -q "plugins/$NAME/kit/enclosures/asustor-as6706t.json" <<<"$LIST" && ok "package holds the Main page labels and the AS6706T profile" || bad "package: badges page or profile"
php "$HERE"/kit/bin/page-scope.php "$HERE"/src/usr/local/emhttp/plugins/$NAME/*.page && ok "pages keep out of the page layout's variables" || bad "page scope"
README=$HERE/README.md; [ -f "$README" ] || README=$HERE/README.public.md   # the private tree keeps it as README.public.md
for f in "$HERE"/docs/screenshots/*.png; do grep -q "($(basename "$f"))\|/$(basename "$f"))" "$README" && ok "README shows $(basename "$f")" || bad "README does not reference $f"; done

# the report's anonymiser knows every drive serial of the example server, SATA ones too (they have no sysfs "serial")
AK=$HERE/tests/.work/anon-server; mkdir -p "$HERE/tests/.work"
if bash "$HERE/tests/mkserver.sh" "$AK" >/dev/null && out=$(php "$HERE/tests/anon-test.php" "$AK" 2>&1); then ok "anonymiser: $(grep -c '^ok' <<<"$out") checks"; else bad "anonymiser:"; grep -v '^ok' <<<"${out:-}"; fi

# moving from Asustor Control: the .plg's migration block in a fake root (settings copied once, stop, plugin remove, fallback)
if out=$(bash "$HERE/tests/migrate-test.sh" 2>&1); then ok "migration from asustor-control: $(grep -c '^ok' <<<"$out") checks"; else bad "migration from asustor-control:"; grep -v '^ok' <<<"$out"; fi

# LED/button/driver-watchdog scripts against fake sysfs trees
if bash "$HERE"/tests/test-leds.sh; then ok "test-leds.sh"; else bad "test-leds.sh"; fi

[ $fail -eq 0 ] && echo "all checks passed" || { echo "checks FAILED"; exit 1; }
