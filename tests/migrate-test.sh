#!/bin/bash
# shellcheck disable=SC2015  # "check && ok || bad" is the test idiom
# migrate-test.sh - the .plg block that moves a server from Asustor Control (asustor-control) to this plugin, run in
# a fake root (ASUSTOR_SYSROOT) with stand-ins for Unraid's plugin command, removepkg and the old rc script.
# Offline; touches no NAS. The block is taken from the built .plg's XML with its entities expanded, as Unraid runs it.
set -euo pipefail
HERE=$(cd "$(dirname "$0")/.." && pwd)
PLG=${MIGRATE_TEST_PLG:-$HERE/asustor-hardware.plg}   # MIGRATE_TEST_PLG: a mutant, to prove a check can fail
fail=0; ok() { echo "ok   $*"; }; bad() { echo "FAIL $*"; fail=1; }
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
O=asustor-control N=asustor-hardware

python3 -I - "$PLG" "$W/migrate.sh" <<'PY'
import sys, xml.dom.minidom as m
d = m.parse(sys.argv[1])
blocks = [f for f in d.getElementsByTagName('FILE')
          if f.getAttribute('Run') == '/bin/bash' and not f.getAttribute('Method')
          and 'O=asustor-control' in ''.join(n.data for i in f.getElementsByTagName('INLINE') for n in i.childNodes)]
if len(blocks) != 1: sys.exit('expected one migration block, found %d' % len(blocks))
open(sys.argv[2], 'w').write(''.join(n.data for n in blocks[0].getElementsByTagName('INLINE')[0].childNodes))
PY
[ -s "$W/migrate.sh" ] && bash -n "$W/migrate.sh" && ok "migration block found in the .plg and parses" || { bad "migration block"; exit 1; }

# the package is downloaded and MD5-checked by a FILE entry before the migration block, so a failed download leaves
# Asustor Control in place (Unraid's plugin command handles FILE entries strictly in order)
python3 -I - "$PLG" <<'PY3' && ok "package fetched and MD5-checked before the migration block" || bad "no download-only package entry before the migration block"
import sys, xml.dom.minidom as m
fs = m.parse(sys.argv[1]).getElementsByTagName('FILE')
def inline(f): return ''.join(n.data for i in f.getElementsByTagName('INLINE') for n in i.childNodes)
mig = [k for k, f in enumerate(fs) if 'O=asustor-control' in inline(f)][0]
dl = [k for k, f in enumerate(fs) if f.getAttribute('Name').endswith('&pkg;') or f.getAttribute('Name').endswith('-x86_64-1.txz')]
dl = [k for k in dl if not fs[k].getAttribute('Run') and fs[k].getElementsByTagName('URL') and fs[k].getElementsByTagName('MD5')]
sys.exit(0 if dl and min(dl) < mig else 1)
PY3

# stand-ins: every call is written to $CALLS; PLUGIN_FAIL=1 makes plugin remove fail without doing anything
mkdir -p "$W/bin"
cat >"$W/bin/plugin" <<'SH'
#!/bin/bash
echo "plugin $*" >>"$CALLS"
[ "${PLUGIN_FAIL:-0}" = 1 ] && { echo "plugin: run failed: '/bin/bash' returned 1"; exit 1; }
[ "$1" = remove ] || exit 1
L=$ASUSTOR_SYSROOT/var/log/plugins/$2; T=$(readlink "$L") || exit 1; rm -f "$L"
bash "$ASUSTOR_SYSROOT/etc/rc.d/rc.asustor-control" stop >/dev/null     # what the old remove script does, in short
rm -f "$ASUSTOR_SYSROOT"/var/log/packages/asustor-control-*; rm -rf "$ASUSTOR_SYSROOT/usr/local/emhttp/plugins/asustor-control"
rm -f "$ASUSTOR_SYSROOT/etc/rc.d/rc.asustor-control"; rm -rf "$ASUSTOR_SYSROOT/var/local/emhttp/plugins/asustor-control"
mkdir -p "$ASUSTOR_SYSROOT/boot/config/plugins-removed"; mv "$ASUSTOR_SYSROOT${T#"$ASUSTOR_SYSROOT"}" "$ASUSTOR_SYSROOT/boot/config/plugins-removed/"
echo "plugin: $2 removed"
SH
cat >"$W/bin/removepkg" <<'SH'
#!/bin/bash
echo "removepkg $*" >>"$CALLS"; rm -f "$ASUSTOR_SYSROOT/var/log/packages/$1"
SH
cat >"$W/bin/cp" <<'SH'
#!/bin/bash
for a in "$@"; do case $a in *"${CP_FAIL_ON:-/nonexistent/}"*) echo "cp: write error" >&2; exit 1 ;; esac; done
/bin/cp "$@" || exit
for a in "$@"; do case $a in *"${CP_CORRUPT_ON:-/nonexistent/}"*) last=${*: -1}; [ -f "$last" ] && echo corrupt >>"$last" ;; esac; done
exit 0
SH
chmod +x "$W/bin/"*

mkold() {   # mkold <root>: Asustor Control installed, with settings, a cached add-on, its own packages and RAM state
  local r=$1
  mkdir -p "$r/boot/config/plugins/$O/kmods" "$r/var/log/plugins" "$r/var/log/packages" "$r/etc/rc.d" \
           "$r/usr/local/emhttp/plugins/$O" "$r/var/local/emhttp/plugins/$O" "$r/var/run/$O"
  printf '<?xml version="1.0"?>\n<PLUGIN name="asustor-control" version="2026.12.13b"/>\n' >"$r/boot/config/plugins/$O.plg"
  ln -s "$r/boot/config/plugins/$O.plg" "$r/var/log/plugins/$O.plg"
  : >"$r/var/log/packages/$O-2026.12.13b-x86_64-1"
  printf '#!/bin/bash\necho "rc.asustor-control $1" >>"$CALLS"\n' >"$r/etc/rc.d/rc.$O"
  printf 'ENCLOSURE_BADGES="no"\n' >"$r/boot/config/plugins/$O/$O.cfg"
  printf '[lcd]\nenabled = true\nscreens = hostname,array\n' >"$r/boot/config/plugins/$O/lcd.ini"
  printf 'kmods=yes\nbay_ports=6,5,4,3,2,1\nbay_order_confirmed=yes\ncopy_short=script\n' >"$r/boot/config/plugins/$O/leds.cfg"
  printf '{"AS6706T":{"order":[1,2,3,4,5,6]}}\n' >"$r/boot/config/plugins/$O/enclosures.json"
  printf '#!/bin/bash\nlogger example\n' >"$r/boot/config/plugins/$O/button-copy-short.sh"
  head -c 4096 /dev/urandom >"$r/boot/config/plugins/$O/kmods/asustor-ledkeys-kmod-6.18.64_Unraid-x86_64-1.txz"
  echo pkg >"$r/boot/config/plugins/$O/$O-2026.12.13b-x86_64-1.txz"; echo md5 >"$r/boot/config/plugins/$O/$O-2026.12.13b-x86_64-1.txz.md5"
  echo "1767225600,133,51,40,1694,2" >"$r/var/local/emhttp/plugins/$O/hwmon-history.csv"
  echo "[2026-01-01 03:12:05] Services started" >"$r/var/local/emhttp/plugins/$O/action.log"
}
sums() { (cd "$1" && find . -type f -print0 | sort -z | xargs -0 md5sum); }
run() {     # run <root> [env...]: the block as Unraid runs it; output in $W/out, exit status echoed
  local r=$1; shift
  env "$@" PATH="$W/bin:$PATH" CALLS="$W/calls" ASUSTOR_SYSROOT="$r" ASUSTOR_PLUGIN_CMD="$W/bin/plugin" bash "$W/migrate.sh" >"$W/out" 2>&1 && echo 0 || echo $?
}

# 1. a server that never had Asustor Control: nothing happens
R1=$W/r1; mkdir -p "$R1"; : >"$W/calls"
rc=$(run "$R1"); [ "$rc" = 0 ] && [ ! -s "$W/out" ] && [ ! -s "$W/calls" ] && [ ! -e "$R1/boot/config/plugins/$N/.migrated-from-$O" ] && [ ! -e "$R1/var/run/$N/migrated" ] \
  && ok "fresh server: exit 0, no output, nothing called, no marker" || bad "fresh server: rc=$rc $(cat "$W/out")"

# 2. Asustor Control installed: settings copied (cfg renamed, own packages left out), stop before remove, plugin remove, plg moved
R2=$W/r2; mkold "$R2"; : >"$W/calls"; B2=$(sums "$R2/boot/config/plugins/$O")
rc=$(run "$R2"); NC=$R2/boot/config/plugins/$N
[ "$rc" = 0 ] && ok "installed: exit 0" || bad "installed: rc=$rc $(cat "$W/out")"
cmp -s "$R2/boot/config/plugins/$O/$O.cfg" "$NC/$N.cfg" && [ ! -e "$NC/$O.cfg" ] && ok "asustor-control.cfg copied as asustor-hardware.cfg" || bad "cfg rename"
okc=1; for f in lcd.ini leds.cfg enclosures.json button-copy-short.sh kmods/asustor-ledkeys-kmod-6.18.64_Unraid-x86_64-1.txz; do cmp -s "$R2/boot/config/plugins/$O/$f" "$NC/$f" || okc=0; done
[ $okc = 1 ] && ok "lcd.ini, leds.cfg, enclosures.json, button script and the cached add-on copied byte for byte" || bad "settings copy"
old_pkgs=("$NC/$O"-*.txz*); [ ! -e "${old_pkgs[0]}" ] && ok "the old plugin's own packages are not copied" || bad "old packages copied"
[ -s "$NC/.migrated-from-$O" ] && [ ! -e "$NC/.migrate-tmp" ] && ok "marker written, no temporary folder left" || bad "marker/tmp"
[ "$B2" = "$(sums "$R2/boot/config/plugins/$O")" ] && ok "the old settings folder is unchanged (md5 of every file)" || bad "old settings folder changed"
[ "$(sed -n 1p "$W/calls")" = "rc.asustor-control stop" ] && grep -qx "plugin remove $O.plg" "$W/calls" && ok "old services stopped first, then plugin remove $O.plg" || bad "call order: $(tr '\n' '|' <"$W/calls")"
[ ! -e "$R2/boot/config/plugins/$O.plg" ] && [ -f "$R2/boot/config/plugins-removed/$O.plg" ] && [ ! -L "$R2/var/log/plugins/$O.plg" ] && ok "asustor-control.plg moved to plugins-removed, not installed" || bad "plg not moved"
cmp -s "$W/r2/var/local/emhttp/plugins/$N/hwmon-history.csv" - <<<"1767225600,133,51,40,1694,2" && grep -q 'Services started' "$R2/var/local/emhttp/plugins/$N/action.log" && ok "chart history and Action Log copied to the new RAM folder" || bad "RAM state"
grep -q "settings are in /.*/boot/config/plugins/$N" "$R2/var/run/$N/migrated" && grep -q "appdata/$N/hwlog" "$R2/var/run/$N/migrated" && ok "install note written for the post-install message" || bad "note"
grep -q 'WARNING' "$W/out" && bad "installed: unexpected warning: $(grep WARNING "$W/out")" || ok "installed: no warning"

# 3. a second run (next boot): nothing copied again, a file deleted since stays deleted
rm -f "$NC/button-copy-short.sh"; : >"$W/calls"
rc=$(run "$R2"); [ "$rc" = 0 ] && [ ! -e "$NC/button-copy-short.sh" ] && [ ! -s "$W/out" ] && [ ! -s "$W/calls" ] && ok "second run: nothing copied again, nothing called" || bad "second run: rc=$rc $(cat "$W/out")"

# 4. plugin remove fails: the block removes what is left itself
R4=$W/r4; mkold "$R4"; : >"$W/calls"
rc=$(run "$R4" PLUGIN_FAIL=1)
[ "$rc" = 0 ] && grep -q 'WARNING: plugin remove asustor-control.plg failed' "$W/out" && [ ! -e "$R4/boot/config/plugins/$O.plg" ] && [ -f "$R4/boot/config/plugins-removed/$O.plg" ] \
  && [ ! -L "$R4/var/log/plugins/$O.plg" ] && [ ! -e "$R4/etc/rc.d/rc.$O" ] && [ ! -e "$R4/usr/local/emhttp/plugins/$O" ] && grep -qx "removepkg $O-2026.12.13b-x86_64-1" "$W/calls" \
  && ! grep -q 'still there' "$W/out" && ok "plugin remove fails: plg moved, link, rc script, pages and package record removed here" || bad "fallback: rc=$rc $(cat "$W/out") | $(tr '\n' '|' <"$W/calls")"

# 5. the .plg on the flash but not installed (no link, as after a failed boot install): removed without plugin remove
R5=$W/r5; mkold "$R5"; rm -f "$R5/var/log/plugins/$O.plg"; : >"$W/calls"
rc=$(run "$R5"); [ "$rc" = 0 ] && ! grep -q '^plugin ' "$W/calls" && [ -f "$R5/boot/config/plugins-removed/$O.plg" ] && [ ! -e "$R5/boot/config/plugins/$O.plg" ] \
  && ok "not installed but on the flash: moved to plugins-removed without plugin remove" || bad "flash-only: rc=$rc $(tr '\n' '|' <"$W/calls")"

# 6. this plugin already has settings of its own: they are kept, the rest is copied
R6=$W/r6; mkold "$R6"; mkdir -p "$R6/boot/config/plugins/$N"; echo 'ENCLOSURE_BADGES="yes"' >"$R6/boot/config/plugins/$N/$N.cfg"; : >"$W/calls"
rc=$(run "$R6"); [ "$rc" = 0 ] && grep -qx 'ENCLOSURE_BADGES="yes"' "$R6/boot/config/plugins/$N/$N.cfg" && grep -q "$N.cfg: Asustor Hardware already has one, kept" "$W/out" \
  && cmp -s "$R6/boot/config/plugins/$O/lcd.ini" "$R6/boot/config/plugins/$N/lcd.ini" && ok "own settings kept, the others copied" || bad "existing cfg: rc=$rc $(cat "$W/out")"

# 7. a copy fails: exit 1, nothing of the old plugin touched, no part of the copy left, no marker
R7=$W/r7; mkold "$R7"; : >"$W/calls"; B7=$(sums "$R7")
rc=$(run "$R7" CP_FAIL_ON=lcd.ini)
[ "$rc" = 1 ] && grep -q 'ERROR: copying .*lcd.ini.* failed; nothing was installed, Asustor Control stays' "$W/out" && [ ! -s "$W/calls" ] \
  && [ "$B7" = "$(sums "$R7" | grep -v "/plugins/$N/")" ] && [ -z "$(ls -A "$R7/boot/config/plugins/$N")" ] && [ -L "$R7/var/log/plugins/$O.plg" ] \
  && ok "failed copy: exit 1, old plugin running and untouched (not stopped), nothing half-copied, no marker" || bad "failed copy: rc=$rc $(cat "$W/out") | $(tr '\n' '|' <"$W/calls") | $(ls -A "$R7/boot/config/plugins/$N")"

# 7b. a copy that succeeds but differs (the diff -r half of the guard): same outcome as a failed copy
R7b=$W/r7b; mkold "$R7b"; : >"$W/calls"; B7b=$(sums "$R7b")
rc=$(run "$R7b" CP_CORRUPT_ON=leds.cfg)
[ "$rc" = 1 ] && grep -q 'ERROR: copying .*leds.cfg.* failed' "$W/out" && [ ! -s "$W/calls" ] && [ "$B7b" = "$(sums "$R7b" | grep -v "/plugins/$N/")" ] \
  && [ -z "$(ls -A "$R7b/boot/config/plugins/$N")" ] && ok "copy that differs from its source: exit 1, nothing stopped or left" || bad "corrupt copy: rc=$rc $(cat "$W/out") | $(ls -A "$R7b/boot/config/plugins/$N")"

# 8. old settings folder only (the plugin was removed earlier): settings copied once, nothing removed
R8=$W/r8; mkdir -p "$R8/boot/config/plugins/$O"; printf 'kmods=no\n' >"$R8/boot/config/plugins/$O/leds.cfg"; : >"$W/calls"
rc=$(run "$R8"); [ "$rc" = 0 ] && cmp -s "$R8/boot/config/plugins/$O/leds.cfg" "$R8/boot/config/plugins/$N/leds.cfg" && [ ! -s "$W/calls" ] && [ -s "$R8/boot/config/plugins/$N/.migrated-from-$O" ] \
  && ok "settings folder only: copied, nothing stopped or removed" || bad "settings only: rc=$rc $(cat "$W/out")"

# 9. post-install: the LED/button add-on is loaded again from the copied cache only after a move and only when on.
# The block's paths are absolute; they are pointed into a fake root here, the logic is the .plg's own.
python3 -I - "$PLG" "$W/post.sh" <<'PY2' || bad "post-install: the kmods reload block (if [ -f /var/run/asustor-hardware/migrated ] ... fi) is not in the .plg"
import sys, re, xml.dom.minidom as m
d = m.parse(sys.argv[1])
t = [''.join(n.data for i in f.getElementsByTagName('INLINE') for n in i.childNodes) for f in d.getElementsByTagName('FILE')]
t = [x for x in t if 'asustor-kmods load' in x]
if len(t) != 1: sys.exit('expected one post-install block with asustor-kmods load, found %d' % len(t))
blk = re.search(r'^if \[ -f /var/run/asustor-hardware/migrated \].*?^fi$', t[0], re.S | re.M)
if not blk: sys.exit('kmods reload block not found')
b = blk.group(0).replace('/usr/local/bin/asustor-kmods', '"$R"/bin/asustor-kmods').replace('/var/run/', '"$R"/var/run/').replace('/boot/', '"$R"/boot/')
open(sys.argv[2], 'w').write(b + '\n')
PY2
if [ -s "$W/post.sh" ] && bash -n "$W/post.sh"; then
  post() {  # post <kmods line or ""> <note yes|no>: prints whether the add-on loader ran
    local r=$W/p$RANDOM; mkdir -p "$r/bin" "$r/var/run/$N" "$r/boot/config/plugins/$N"
    printf '#!/bin/bash\necho "kmods $*" >>"%s/kcalls"\n' "$r" >"$r/bin/asustor-kmods"; chmod +x "$r/bin/asustor-kmods"
    [ -n "$1" ] && printf 'leds_enabled=yes\n%s\n' "$1" >"$r/boot/config/plugins/$N/leds.cfg"
    [ "$2" = yes ] && echo note >"$r/var/run/$N/migrated"
    R=$r bash "$W/post.sh" >/dev/null 2>&1; [ -s "$r/kcalls" ] && cat "$r/kcalls" || echo none
  }
  [ "$(post 'kmods=yes' yes)" = "kmods load" ] && ok "post-install after a move, kmods=yes: add-on loaded again" || bad "post-install kmods=yes + note"
  [ "$(post 'kmods="yes"' yes)" = "kmods load" ] && ok "post-install after a move, kmods=\"yes\": add-on loaded again" || bad "post-install quoted yes"
  [ "$(post 'kmods=no' yes)" = none ] && ok "post-install after a move, kmods=no: add-on left alone" || bad "post-install kmods=no"
  [ "$(post '' yes)" = none ] && ok "post-install after a move, no leds.cfg: add-on left alone" || bad "post-install no leds.cfg"
  [ "$(post 'kmods=yes' no)" = none ] && ok "post-install without a move: add-on left to the rc script" || bad "post-install without note"
else bad "post-install kmods block not extracted"; fi

[ $fail = 0 ] && echo "migrate-test: all passed" || echo "migrate-test: FAILED"
exit $fail
