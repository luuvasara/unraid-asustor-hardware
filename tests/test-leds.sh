#!/bin/bash
# shellcheck disable=SC2086,SC2034,SC2015  # "check && ok || bad" is the test idiom
# test-leds.sh - offline tests for the LED/button/driver-watchdog parts. Builds fake /sys, /proc,
# /var/local/emhttp trees under a temp dir and runs the real scripts against them through
# ASUSTOR_SYSROOT. Touches no hardware and no NAS. Bay layout mirrors an AS6706T (made-up disks).
set -uo pipefail
HERE=$(cd "$(dirname "$0")/.." && pwd)
case "$HERE" in *" "*)           # the checks below are eval'd strings: run through a space-free symlink
    L=$(mktemp -d); ln -s "$HERE" "$L/repo"; bash "$L/repo/tests/test-leds.sh"; rc=$?; rm -rf "$L"; exit $rc ;; esac
BIN=$HERE/src/usr/local/bin
fail=0; ok() { echo "ok   $*"; }; bad() { echo "FAIL $*"; fail=1; }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }
waitfor() { local i; for i in $(seq "${2:-80}"); do eval "$1" && return 0; sleep 0.1; done; return 1; }   # $1 condition, $2 tenths of a second
# End a daemon that was started with &: TERM, at most 15 s for it to go, then a FAIL line and KILL. A daemon that
# misses the TERM must fail the run, not hold it (`kill; wait` alone waits without an end).
endd() {                       # $1 pid, $2 what it is, for the FAIL line
    kill "$1" 2>/dev/null
    waitfor "! kill -0 $1 2>/dev/null" 150 || { bad "$2: still running 15 s after TERM"; kill -9 "$1" 2>/dev/null; }
    wait "$1" 2>/dev/null
}
T=$(mktemp -d -p "$HERE/tests" .work.XXXXXX) || { echo "FAIL no work folder under $HERE/tests"; exit 2; }; trap 'rm -rf "$T"' EXIT
KV=6.18.58-Unraid

mkroot() {                     # $1 root: AS6706T-like tree
    local r=$1 b n
    mkdir -p "$r"/var/run "$r"/var/local/emhttp/plugins/asustor-hardware "$r"/boot/config/plugins/asustor-hardware \
             "$r"/proc/sys/kernel/random "$r"/lib/modules/$KV/kernel/drivers/{platform/x86,hwmon,gpio} \
             "$r"/usr/local/emhttp/webGui/scripts "$r"/usr/local/emhttp/plugins/asustor-hardware
    echo "boot-A" > "$r"/proc/sys/kernel/random/boot_id
    for m in asustor asustor_it87 asustor_gpio_it87 leds_gpio gpio_keys_polled; do mkdir -p "$r"/sys/module/$m; done
    touch "$r"/lib/modules/$KV/kernel/drivers/platform/x86/asustor.ko.xz "$r"/lib/modules/$KV/kernel/drivers/hwmon/asustor_it87.ko.xz \
          "$r"/lib/modules/$KV/kernel/drivers/gpio/asustor_gpio_it87.ko.xz
    printf '#!/bin/bash\necho "$*" >> %s/notify.calls\n' "$r" > "$r"/usr/local/emhttp/webGui/scripts/notify
    chmod +x "$r"/usr/local/emhttp/webGui/scripts/notify
    # ASM1166 at 0000:01:00.0 with ata1..6, plus an onboard controller ata7 that is not a bay
    local asm="$r/sys/devices/pci0000:00/0000:00:1c.0/0000:01:00.0" onb="$r/sys/devices/pci0000:00/0000:00:17.0"
    mkdir -p "$asm" "$onb" "$r"/sys/class/ata_port "$r"/sys/block
    echo 0x1b21 > "$asm/vendor"; echo 0x1166 > "$asm/device"; echo 0x8086 > "$onb/vendor"; echo 0x4dd3 > "$onb/device"
    for n in 1 2 3 4 5 6; do mkdir -p "$asm/ata$n" "$r/sys/class/ata_port/ata$n"; ln -s "$asm/ata$n" "$r/sys/class/ata_port/ata$n/device"; done
    mkdir -p "$onb/ata7" "$r/sys/class/ata_port/ata7"; ln -s "$onb/ata7" "$r/sys/class/ata_port/ata7/device"
    # disks: ata1->sdb ata2->sdc ata3->sdd ata5->sdf (bay 4 and 6 empty), ata7->sdh (not a bay)
    for x in 1:sdb 2:sdc 3:sdd 5:sdf 7:sdh; do
        n=${x%%:*}; b=${x#*:}; local base=$asm; [ "$n" = 7 ] && base=$onb
        mkdir -p "$base/ata$n/host$n/target/block/$b"; echo "100 0 800 10 50 0 400 5 0 20 15" > "$base/ata$n/host$n/target/block/$b/stat"
        ln -s "$base/ata$n/host$n/target/block/$b" "$r/sys/block/$b"
    done
    # LED class devices (plain files stand in for sysfs attributes)
    for l in green:status red:status power:lcd blue:power sata{1..6}:green:disk sata{1..6}:red:disk; do
        mkdir -p "$r/sys/class/leds/$l"
        echo "[none] oneshot timer heartbeat" > "$r/sys/class/leds/$l/trigger"
        for a in brightness delay_on delay_off invert shot; do echo 0 > "$r/sys/class/leds/$l/$a"; done
    done
    cat > "$r"/var/local/emhttp/disks.ini <<'EOF'
["parity"]
name="parity"
device="sdf"
status="DISK_OK"
numErrors="0"
["disk1"]
name="disk1"
device="sdb"
status="DISK_OK"
numErrors="0"
["disk2"]
name="disk2"
device="sdc"
status="DISK_DSBL"
numErrors="0"
["disk3"]
name="disk3"
device="sdd"
status="DISK_OK"
numErrors="7"
EOF
    printf 'mdState="STARTED"\nmdResync="0"\nmdNumDisabled="1"\nmdNumInvalid="0"\nmdNumMissing="0"\nfsState="Started"\n' > "$r"/var/local/emhttp/var.ini
}

# ---------------------------------------------------------------- drivercheck
R1=$T/dc; mkroot "$R1"
out=$(ASUSTOR_SYSROOT=$R1 ASUSTOR_KVER=$KV bash "$BIN"/asustor-drivercheck --notify); rc=$?
check "drivercheck: all loaded -> ok, exit 0" "[ $rc -eq 0 ] && grep -q '\"state\":\"ok\"' $R1/var/local/emhttp/plugins/asustor-hardware/drivers.json"
check "drivercheck: no notification when ok" "[ ! -f $R1/notify.calls ]"
rm -rf "$R1"/sys/module/asustor_it87 "$R1"/sys/module/asustor_gpio_it87
out=$(ASUSTOR_SYSROOT=$R1 ASUSTOR_KVER=$KV bash "$BIN"/asustor-drivercheck --notify); rc=$?
check "drivercheck: installed-but-not-loaded -> missing, exit 1, 'reboot' hint" "[ $rc -eq 1 ] && grep -q 'not loaded' <<<\"\$out\""
rm -rf "$R1"/sys/module/asustor; rm -f "$R1"/lib/modules/$KV/kernel/drivers/hwmon/asustor_it87.ko.xz "$R1"/lib/modules/$KV/kernel/drivers/gpio/asustor_gpio_it87.ko.xz "$R1"/var/local/emhttp/plugins/asustor-hardware/drivers-notified
rm -f "$R1"/notify.calls
NEWKV=6.18.99-Unraid
out=$(ASUSTOR_SYSROOT=$R1 ASUSTOR_KVER=$NEWKV bash "$BIN"/asustor-drivercheck --notify); rc=$?
J=$R1/var/local/emhttp/plugins/asustor-hardware/drivers.json
check "drivercheck: kernel update w/o build -> missing + not_installed listed" "[ $rc -eq 1 ] && grep -q '\"not_installed\":\[\"asustor\",\"asustor_it87\",\"asustor_gpio_it87\"\]' $J"
check "drivercheck: drivers.json is valid JSON" "python3 -c 'import json,sys; json.load(open(sys.argv[1]))' $J"
check "drivercheck: one notification raised (alert, names kernel)" "[ \$(wc -l < $R1/notify.calls) -eq 1 ] && grep -q -- '-i alert' $R1/notify.calls && grep -q $NEWKV $R1/notify.calls"
ASUSTOR_SYSROOT=$R1 ASUSTOR_KVER=$NEWKV bash "$BIN"/asustor-drivercheck --notify >/dev/null
ASUSTOR_SYSROOT=$R1 ASUSTOR_KVER=$NEWKV bash "$BIN"/asustor-drivercheck --notify >/dev/null
check "drivercheck: same boot -> no repeat notification" "[ \$(wc -l < $R1/notify.calls) -eq 1 ]"
echo boot-B > "$R1"/proc/sys/kernel/random/boot_id
ASUSTOR_SYSROOT=$R1 ASUSTOR_KVER=$NEWKV bash "$BIN"/asustor-drivercheck --notify >/dev/null
check "drivercheck: next boot -> notifies again" "[ \$(wc -l < $R1/notify.calls) -eq 2 ]"
R2=$T/dc2; mkroot "$R2"; rm -rf "$R2"/sys/module/leds_gpio; echo kmods=yes > "$R2"/boot/config/plugins/asustor-hardware/leds.cfg
ASUSTOR_SYSROOT=$R2 ASUSTOR_KVER=$KV bash "$BIN"/asustor-drivercheck --notify >/dev/null; rc=$?
check "drivercheck: add-on enabled but not loaded -> warn (exit 0, no notification)" "[ $rc -eq 0 ] && grep -q '\"state\":\"warn\"' $R2/var/local/emhttp/plugins/asustor-hardware/drivers.json && [ ! -f $R2/notify.calls ]"

# ---------------------------------------------------------------- hwmon degraded mode
R3=$T/hw; mkroot "$R3"; rm -rf "$R3"/sys/module/asustor_it87
mkdir -p "$R3"/sys/class/hwmon/hwmon0; echo coretemp > "$R3"/sys/class/hwmon/hwmon0/name
ASUSTOR_SYSROOT=$R3 ASUSTOR_KVER=$NEWKV ASUSTOR_DEGRADED_ONCE=1 timeout 20 bash "$BIN"/asustor-hwmon 2>/dev/null; rc=$?
S=$R3/var/local/emhttp/plugins/asustor-hardware/hwlog-status.json
check "hwmon: no fan chip -> stays up (degraded), exit 0 via test hook" "[ $rc -eq 0 ]"
check "hwmon: that exit leaves no pid file behind" "[ ! -e $R3/var/run/asustor-hwmon.pid ]"
check "hwmon: status says why + drivers field" "grep -q 'no fan sensor chip' $S && grep -q '\"drivers\":\"missing: asustor_it87\"' $S"
check "hwmon: Action Log records missing drivers with kernel" "grep -q 'Asustor drivers: missing: asustor_it87 (kernel $NEWKV)' $R3/var/local/emhttp/plugins/asustor-hardware/action.log"

# ---------------------------------------------------------------- asustor-leds
R4=$T/leds; mkroot "$R4"
L=$R4/sys/class/leds; SD=$R4/var/local/emhttp/plugins/asustor-hardware
echo "idle_poll_ms=200" > "$R4"/boot/config/plugins/asustor-hardware/leds.cfg   # keep the 20-pass run short
echo "2 20" > "$SD/locate.req"
( ASUSTOR_SYSROOT=$R4 ASUSTOR_ONESHOT=20 bash "$BIN"/asustor-leds 2>"$T/leds.err" ) & LP=$!
# the first pass only records the counters, so the I/O must come after it: wait until the daemon has written its first
# state (that is just before the first pass), then one poll interval; a fixed wait made a slow start look like a lost blink
waitfor "[ -s $SD/leds.json ]"; sleep 0.4
STATF=$(readlink -f "$R4/sys/block/sdd")/stat; echo "130 0 900 12 50 0 400 5 0 22 17" > "$STATF"   # I/O on bay 3
wait $LP; rc=$?
J=$SD/leds.json
check "leds: daemon ran 20 passes, exit 0" "[ $rc -eq 0 ]"
check "leds: leds.json valid JSON" "python3 -c 'import json,sys; json.load(open(sys.argv[1]))' $J"
check "leds: bays mapped by ASM1166 port (1=sdb 2=sdc 3=sdd 4=- 5=sdf 6=-; onboard sdh ignored)" \
  "python3 -c 'import json,sys; b=json.load(open(sys.argv[1]))[\"bays\"]; sys.exit(0 if [x[\"dev\"] for x in b]==[\"sdb\",\"sdc\",\"sdd\",\"\",\"sdf\",\"\"] else 1)' $J"
check "leds: green LEDs of occupied bays use inverted oneshot" "[ \"\$(cat $L/sata1:green:disk/trigger)\" = oneshot ] && [ \"\$(cat $L/sata1:green:disk/invert)\" = 1 ]"
check "leds: empty bay green LED off" "[ \"\$(cat $L/sata4:green:disk/brightness)\" = 0 ] && [ \"\$(cat $L/sata4:green:disk/trigger)\" = none ]"
check "leds: I/O on bay 3 fired a oneshot blink" "[ \"\$(cat $L/sata3:green:disk/shot)\" = 1 ]"
check "leds: no I/O on bay 1 -> no blink" "[ \"\$(cat $L/sata1:green:disk/shot)\" = 0 ]"
check "leds: DISK_DSBL (bay 2) is located -> red blinking via timer" "[ \"\$(cat $L/sata2:red:disk/trigger)\" = timer ] && [ \"\$(cat $L/sata2:red:disk/delay_on)\" = 250 ]"
check "leds: read errors (bay 3, numErrors=7) -> red fault on" "[ \"\$(cat $L/sata3:red:disk/brightness)\" = 1 ]"
check "leds: healthy disk (bay 1) -> red off" "[ \"\$(cat $L/sata1:red:disk/brightness)\" = 0 ]"
check "leds: locate request consumed and reported" "[ ! -f $SD/locate.req ] && grep -q '\"locate_bay\":2' $J"
check "leds: array started -> green:status steady on" "[ \"\$(cat $L/green:status/trigger)\" = none ] && [ \"\$(cat $L/green:status/brightness)\" = 1 ]"
check "leds: mdNumDisabled=1 -> red:status on" "[ \"\$(cat $L/red:status/brightness)\" = 1 ]"
check "leds: never touches power:* LEDs" "[ \"\$(cat $L/power:lcd/brightness)\" = 0 ] && grep -q '^\[none\]' $L/power:lcd/trigger"
# parity check running + array healthy
for t in "$L"/*/trigger; do echo "[none] oneshot timer heartbeat" > "$t"; done   # plain files keep the last write
printf 'mdState="STARTED"\nmdResync="123456"\nmdNumDisabled="0"\nmdNumInvalid="0"\nmdNumMissing="0"\n' > "$R4"/var/local/emhttp/var.ini
ASUSTOR_SYSROOT=$R4 ASUSTOR_ONESHOT=1 bash "$BIN"/asustor-leds 2>>"$T/leds.err"
check "leds: parity check -> green:status slow blink, red:status off" "[ \"\$(cat $L/green:status/trigger)\" = timer ] && [ \"\$(cat $L/green:status/delay_on)\" = 1000 ] && [ \"\$(cat $L/red:status/brightness)\" = 0 ]"
for t in "$L"/*/trigger; do echo "[none] oneshot timer heartbeat" > "$t"; done
echo "bay_ports=6,5,4,3,2,1" > "$R4"/boot/config/plugins/asustor-hardware/leds.cfg
ASUSTOR_SYSROOT=$R4 ASUSTOR_ONESHOT=1 bash "$BIN"/asustor-leds 2>>"$T/leds.err"
check "leds: bay_ports override reverses the map" \
  "python3 -c 'import json,sys; b=json.load(open(sys.argv[1]))[\"bays\"]; sys.exit(0 if [x[\"dev\"] for x in b]==[\"\",\"sdf\",\"\",\"sdd\",\"sdc\",\"sdb\"] else 1)' $J"
R5=$T/noleds; mkroot "$R5"; rm -rf "$R5"/sys/class/leds
ASUSTOR_SYSROOT=$R5 timeout 5 bash "$BIN"/asustor-leds 2>>"$T/leds.err"; rc=$?
check "leds: no LED class devices -> exits 0 at once" "[ $rc -eq 0 ]"

# CPU cost of the real loop (200 ms poll, 4 occupied bays, idle disks) over 20 s
rm -f "$R4"/boot/config/plugins/asustor-hardware/leds.cfg
ASUSTOR_SYSROOT=$R4 bash "$BIN"/asustor-leds 2>>"$T/leds.err" & DP=$!
sleep 20
read -r -a st < /proc/$DP/stat; ticks=$(( st[13] + st[14] + st[15] + st[16] )); hz=$(getconf CLK_TCK)
endd $DP "leds: the daemon of the CPU run"
pct=$(awk -v t=$ticks -v hz=$hz 'BEGIN{printf "%.2f", 100*t/hz/20}')
echo "info leds daemon CPU over 20 s on this host: $ticks ticks = ${pct}% of one core (children included)"
check "leds: daemon CPU < 2% of one core" "awk -v p=$pct 'BEGIN{exit !(p < 2)}'"
check "leds: TERM restores a plain panel (status steady on, reds off)" "[ \"\$(cat $L/green:status/brightness)\" = 1 ] && [ \"\$(cat $L/sata3:red:disk/brightness)\" = 0 ] && [ ! -f $R4/var/run/asustor-leds.pid ]"
# what the daemon says on stderr ends up in /var/log/asustor-leds.log, which nothing rotates: with empty bays (4 and 6 here)
# it must stay at its start line, not grow by an error line per empty bay every 5 s
check "leds: stderr of all runs above holds nothing but start lines" "[ -s $T/leds.err ] && ! grep -vE '^asustor-leds( started: |: no Asustor LED devices)' $T/leds.err | grep -m3 ."
# the loop's timer is a FIFO; when it cannot be set up the daemon must not start (it would spin without a pause)
RF=$T/ledsf; mkroot "$RF"; mkdir -p "$RF"/var/run/asustor-leds.tick/x
t0=$(date +%s%N); ASUSTOR_SYSROOT=$RF ASUSTOR_ONESHOT=30 timeout 30 bash "$BIN"/asustor-leds 2>"$T/ledsf.err"; rc=$?; t1=$(date +%s%N)
check "leds: timer FIFO cannot be set up -> not started (exit 1, says so), instead of 30 passes without a pause" "[ $rc -eq 1 ] && grep -q 'cannot set up .*asustor-leds.tick' $T/ledsf.err && [ ! -e $RF/var/local/emhttp/plugins/asustor-hardware/leds.json ]"
ASUSTOR_SYSROOT=$RF timeout 20 bash "$BIN"/asustor-leds 2>>"$T/ledsf.err"; rc=$?      # as a daemon (not the test mode above): it writes a pid file first
check "leds: started as a daemon with that FIFO: exit 1, and that early exit leaves no pid file behind" "[ $rc -eq 1 ] && [ ! -e $RF/var/run/asustor-leds.pid ]"
echo "info leds with an unusable timer FIFO: exit $rc after $(( (t1 - t0) / 1000000 )) ms"
# TERM while the clean-up takes longer than the loop's wait. The clean-up ran inside the loop's timed read; when that
# read's time ran out while the clean-up was reading the pid file, bash went back to the loop and dropped the rest:
# the daemon stayed (until rc's KILL ten seconds later) and so did its pid file. That happened now and then; a cat
# that takes 1.5 s makes every TERM such a one.
RS=$T/ledss; mkroot "$RS"; mkdir -p "$T/slowbin"; printf '#!/bin/bash\nsleep 1.5\nexec %s "$@"\n' "$(command -v cat)" > "$T/slowbin/cat"; chmod +x "$T/slowbin/cat"
ASUSTOR_SYSROOT=$RS PATH="$T/slowbin:$PATH" bash "$BIN"/asustor-leds 2>"$T/ledss.err" & SP=$!
waitfor "grep -q 'asustor-leds started' $T/ledss.err"; sleep 1.3
kill $SP; waitfor "! kill -0 $SP 2>/dev/null" 100
check "leds: TERM ends the daemon also when its clean-up outlasts the loop's wait (ended, pid file gone, status LED steady on)" "! kill -0 $SP 2>/dev/null && [ ! -e $RS/var/run/asustor-leds.pid ] && [ \"\$(cat $RS/sys/class/leds/green:status/brightness)\" = 1 ]"
kill -9 $SP 2>/dev/null; wait $SP 2>/dev/null
# and TERM is acted on at once, not when the loop's wait is over (5 s here)
echo "idle_poll_ms=5000" > "$RS"/boot/config/plugins/asustor-hardware/leds.cfg
ASUSTOR_SYSROOT=$RS bash "$BIN"/asustor-leds 2>"$T/ledss2.err" & SP=$!
waitfor "grep -q 'asustor-leds started' $T/ledss2.err"; sleep 1
t0=$(date +%s%N); kill $SP; waitfor "! kill -0 $SP 2>/dev/null" 100; t1=$(date +%s%N)
check "leds: TERM is acted on at once, not at the end of the loop's wait (5 s here): ended within 2 s, pid file gone" "! kill -0 $SP 2>/dev/null && [ $(( (t1 - t0) / 1000000 )) -lt 2000 ] && [ ! -e $RS/var/run/asustor-leds.pid ]"
kill -9 $SP 2>/dev/null; wait $SP 2>/dev/null
# hot swap within a minute: sdd leaves bay 3 and comes back in bay 4 under the same name
RM=$T/ledsm; mkroot "$RM"; ASM=$RM/sys/devices/pci0000:00/0000:00:1c.0/0000:01:00.0; JM=$RM/var/local/emhttp/plugins/asustor-hardware/leds.json
ASUSTOR_SYSROOT=$RM ASUSTOR_MAP_S=1 bash "$BIN"/asustor-leds 2>"$T/ledsm.err" & MP=$!
waitfor "grep -q 'asustor-leds started' $T/ledsm.err && [ -s $JM ]"
bays() { python3 -c 'import json,sys; print(" ".join("%d=%s" % (x["bay"], x["dev"] or "-") for x in json.load(open(sys.argv[1]))["bays"]))' "$JM" 2>/dev/null; }
check "leds: map at start 1=sdb 2=sdc 3=sdd 4=- 5=sdf 6=-" "[ \"\$(bays)\" = '1=sdb 2=sdc 3=sdd 4=- 5=sdf 6=-' ]"
mv "$ASM/ata3/host3" "$ASM/ata4/host3"; ln -sfn "$ASM/ata4/host3/target/block/sdd" "$RM/sys/block/sdd"
waitfor "[ \"\$(bays)\" = '1=sdb 2=sdc 3=- 4=sdd 5=sdf 6=-' ]" 120
check "leds: a drive that moved to another bay under the same name is followed (3=- 4=sdd)" "[ \"\$(bays)\" = '1=sdb 2=sdc 3=- 4=sdd 5=sdf 6=-' ]"
check "leds: bay 3 is now dark, the fault LED of the drive with read errors is on bay 4" "[ \"\$(cat $RM/sys/class/leds/sata3:red:disk/brightness)\" = 0 ] && [ \"\$(cat $RM/sys/class/leds/sata4:red:disk/brightness)\" = 1 ] && [ \"\$(cat $RM/sys/class/leds/sata3:green:disk/brightness)\" = 0 ]"
endd $MP "leds: the daemon of the bay map run"
# a Stop that the page writes while the daemon is taking the previous request must not be deleted unread
RL=$T/ledsl; mkroot "$RL"; SL=$RL/var/local/emhttp/plugins/asustor-hardware; echo "2 600" > "$SL/locate.req"; echo "stop 0" > "$T/stop.next"
ASUSTOR_SYSROOT=$RL ASUSTOR_ONESHOT=1 ASUSTOR_TEST_LOCATE_NEXT=$T/stop.next bash "$BIN"/asustor-leds 2>"$T/ledsl.err"
check "leds: the locate request was taken and the Stop was written during it (control)" "[ ! -e $T/stop.next ] && grep -q 'LED locate: bay 2 for 600s' $SL/action.log"
check "leds: a Stop that arrives while a request is being taken is still obeyed (locate ended, red LED of bay 2 steady)" "grep -q '\"locate_bay\":-1' $SL/leds.json && [ \"\$(cat $RL/sys/class/leds/sata2:red:disk/trigger)\" = none ] && [ ! -e $SL/locate.req ] && [ ! -e $SL/locate.req.taken ]"

# ---------------------------------------------------------------- sleep blink
# Unraid's disks.ini says spundown="1" for a disk in standby (an AS6706T on 2026-12-18: all six bays 1 when idle). The bay's
# green LED then blinks slowly with the kernel's timer trigger; I/O puts it back to steady on (inverted oneshot) at once.
RZ=$T/ledsz; mkroot "$RZ"; LZ=$RZ/sys/class/leds; SZ=$RZ/var/local/emhttp/plugins/asustor-hardware; JZ=$SZ/leds.json
CZ=$RZ/boot/config/plugins/asustor-hardware/leds.cfg
spin() {                       # $1 spundown of disk1 (sdb, bay 1), $2 of parity (sdf, bay 5); disk2 (sdc, bay 2) is awake,
    cat > "$RZ"/var/local/emhttp/disks.ini <<EOF
["parity"]
name="parity"
device="sdf"
status="DISK_OK"
numErrors="0"
spundown="$2"
["disk1"]
name="disk1"
device="sdb"
status="DISK_OK"
numErrors="0"
spundown="$1"
["disk2"]
name="disk2"
device="sdc"
status="DISK_OK"
numErrors="0"
spundown="0"
["disk4"]
name="disk4"
device=""
status="DISK_NP"
spundown="1"
EOF
}                              # sdd (bay 3) is not listed (an unassigned device); disk4 is an empty slot
trig() { cat "$LZ/sata$1:green:disk/trigger"; }
zbay() { python3 -c 'import json,sys; b=json.load(open(sys.argv[1]))["bays"][int(sys.argv[2])-1]; print("%s/%s" % (b.get("spundown"), b.get("sleep_blink")))' "$JZ" "$1" 2>/dev/null; }
resettrig() { for t in "$LZ"/*/trigger; do echo "${1:-[none] oneshot timer heartbeat}" > "$t"; done; }
spin 1 1; echo "idle_poll_ms=200" > "$CZ"
ASUSTOR_SYSROOT=$RZ ASUSTOR_ONESHOT=2 bash "$BIN"/asustor-leds 2>"$T/ledsz.err"
check "sleep: spun-down disks (bays 1 and 5) -> green LED on the timer trigger, 2000 ms on, 2000 ms off" "[ \"\$(trig 1)\" = timer ] && [ \"\$(cat $LZ/sata1:green:disk/delay_on)\" = 2000 ] && [ \"\$(cat $LZ/sata1:green:disk/delay_off)\" = 2000 ] && [ \"\$(trig 5)\" = timer ]"
check "sleep: awake disk (bay 2, spundown=0) keeps the inverted oneshot (control)" "[ \"\$(trig 2)\" = oneshot ] && [ \"\$(cat $LZ/sata2:green:disk/invert)\" = 1 ]"
check "sleep: disk not in disks.ini (bay 3) keeps the inverted oneshot; empty bay 4 stays off" "[ \"\$(trig 3)\" = oneshot ] && [ \"\$(trig 4)\" = none ] && [ \"\$(cat $LZ/sata4:green:disk/brightness)\" = 0 ]"
check "sleep: leds.json says spundown/sleep_blink per bay (1: 1/1, 2: 0/0, 3: 0/0, 5: 1/1)" "[ \"\$(zbay 1) \$(zbay 2) \$(zbay 3) \$(zbay 5)\" = '1/1 0/0 0/0 1/1' ]"
check "sleep: an empty slot with spundown=1 in disks.ini writes nothing to stderr" "grep -q '^asustor-leds started: ' $T/ledsz.err && ! grep -v '^asustor-leds started: ' $T/ledsz.err | grep -m3 ."
# I/O on a sleeping disk: back to steady at the next pass, kept while disks.ini still says spundown=1, asleep again once
# disks.ini has said 0 and then 1 again; the real loop at its default 1 s idle poll
rm -f "$CZ"; resettrig
ASUSTOR_SYSROOT=$RZ bash "$BIN"/asustor-leds 2>"$T/ledsz2.err" & ZP=$!
waitfor "[ \"\$(trig 1)\" = timer ]" 50
check "sleep: real loop: bay 1 sleep blink at start" "[ \"\$(trig 1)\" = timer ]"
sleep 1.5
STZ=$(readlink -f "$RZ/sys/block/sdb")/stat; echo "131 0 904 12 50 0 400 5 1 22 17" > "$STZ"; t0=$(date +%s%N)
waitfor "[ \"\$(trig 1)\" = oneshot ] && [ \"\$(cat $LZ/sata1:green:disk/shot)\" = 1 ]" 30; t1=$(date +%s%N); wake_ms=$(( (t1 - t0) / 1000000 ))   # the shot is written just after the trigger
echo "info sleep: I/O on a sleeping disk -> steady again after $wake_ms ms (idle poll 1000 ms)"
check "sleep: I/O on sleeping bay 1 -> inverted oneshot within 1.5 s, before disks.ini changes, and the I/O flash fired" "[ \"\$(trig 1)\" = oneshot ] && [ $wake_ms -lt 1500 ] && [ \"\$(cat $LZ/sata1:green:disk/invert)\" = 1 ] && [ \"\$(cat $LZ/sata1:green:disk/shot)\" = 1 ]"
sleep 6
check "sleep: a 5 s cycle later disks.ini still says spundown=1: bay 1 stays awake, bay 5 (no I/O) still asleep (control)" "[ \"\$(trig 1)\" = oneshot ] && [ \"\$(trig 5)\" = timer ] && [ \"\$(zbay 1)\" = 1/0 ]"
spin 0 1; waitfor "[ \"\$(zbay 1)\" = 0/0 ]" 70
check "sleep: disks.ini says disk1 awake (spundown=0)" "[ \"\$(zbay 1)\" = 0/0 ] && [ \"\$(trig 1)\" = oneshot ]"
spin 1 1; waitfor "[ \"\$(trig 1)\" = timer ] && [ \"\$(zbay 1)\" = 1/1 ]" 70   # leds.json is written after the trigger
check "sleep: spun down again -> sleep blink at the next 5 s cycle (not 60 s after the I/O)" "[ \"\$(trig 1)\" = timer ] && [ \"\$(zbay 1)\" = 1/1 ]"
endd $ZP "sleep: the daemon of the sleep run"
check "sleep: TERM leaves bay 1 steady on (trigger none, brightness 1)" "[ \"\$(trig 1)\" = none ] && [ \"\$(cat $LZ/sata1:green:disk/brightness)\" = 1 ]"
# no further I/O and disks.ini never changes: after ASUSTOR_WAKE_S (60 s in use, 1 s here) the bay sleeps again
resettrig; echo "idle_poll_ms=200" > "$CZ"
( ASUSTOR_SYSROOT=$RZ ASUSTOR_WAKE_S=1 ASUSTOR_ONESHOT=30 bash "$BIN"/asustor-leds 2>>"$T/ledsz.err" ) & ZP=$!
waitfor "[ \"\$(trig 1)\" = timer ]" 50; sleep 0.5; echo "132 0 908 12 50 0 400 5 0 23 18" > "$STZ"
waitfor "[ \"\$(trig 1)\" = oneshot ]" 20; woke=$(trig 1)
wait $ZP
check "sleep: woken by I/O, then no I/O for longer than the wake time while disks.ini says spun down -> sleep blink again" "[ \"$woke\" = oneshot ] && [ \"\$(trig 1)\" = timer ]"
# off switch, own rhythm, values out of range, no timer trigger
resettrig; printf 'sleep_blink=no\nidle_poll_ms=200\n' > "$CZ"
ASUSTOR_SYSROOT=$RZ ASUSTOR_ONESHOT=1 bash "$BIN"/asustor-leds 2>>"$T/ledsz.err"
check "sleep: sleep_blink=no -> spun-down bay 1 keeps the inverted oneshot" "[ \"\$(trig 1)\" = oneshot ] && [ \"\$(zbay 1)\" = 1/0 ]"
resettrig; printf 'sleep_blink_on_ms=2800\nsleep_blink_off_ms=0200\n' > "$CZ"
ASUSTOR_SYSROOT=$RZ ASUSTOR_ONESHOT=1 bash "$BIN"/asustor-leds 2>>"$T/ledsz.err"
check "sleep: own rhythm 2800/0200 -> delay_on 2800, delay_off 200 (leading zero read as decimal)" "[ \"\$(trig 1)\" = timer ] && [ \"\$(cat $LZ/sata1:green:disk/delay_on)\" = 2800 ] && [ \"\$(cat $LZ/sata1:green:disk/delay_off)\" = 200 ]"
resettrig; printf 'sleep_blink_on_ms=50\nsleep_blink_off_ms=abc\n' > "$CZ"
ASUSTOR_SYSROOT=$RZ ASUSTOR_ONESHOT=1 bash "$BIN"/asustor-leds 2>>"$T/ledsz.err"
check "sleep: 50 and abc are out of range -> 2000/2000" "[ \"\$(cat $LZ/sata1:green:disk/delay_on)\" = 2000 ] && [ \"\$(cat $LZ/sata1:green:disk/delay_off)\" = 2000 ]"
resettrig "[none] oneshot heartbeat"; rm -f "$CZ"
ASUSTOR_SYSROOT=$RZ ASUSTOR_ONESHOT=1 bash "$BIN"/asustor-leds 2>>"$T/ledsz.err"
check "sleep: no timer trigger loaded -> spun-down bay 1 keeps the inverted oneshot, no software blink" "[ \"\$(trig 1)\" = oneshot ] && [ \"\$(zbay 1)\" = 1/0 ]"
check "sleep: stderr of the sleep runs holds nothing but start lines" "[ -s $T/ledsz.err ] && ! cat $T/ledsz.err $T/ledsz2.err | grep -vE '^asustor-leds started: ' | grep -m3 ."

# ---------------------------------------------------------------- asustor-buttons
R6=$T/btn; mkroot "$R6"
printf 'copy_short=log\ncopy_long=locate\nlong_press_s=3\n' > "$R6"/boot/config/plugins/asustor-hardware/leds.cfg
python3 -I - "$T/events.bin" <<'EOF'
import struct, sys
def ev(sec, usec, typ, code, val): return struct.pack('<qqHHi', sec, usec, typ, code, val)
d = b''.join([
    ev(1000, 100000, 1, 133, 1), ev(1000, 100000, 0, 0, 0),   # press
    ev(1000, 400000, 1, 133, 0), ev(1000, 400000, 0, 0, 0),   # release after 300 ms
    ev(2000, 900000, 1, 116, 1), ev(2000, 950000, 1, 116, 0), # KEY_POWER: ignored
    ev(3000, 500000, 1, 133, 1), ev(3004, 200000, 1, 133, 0), # long: 3.7 s
])
open(sys.argv[1], 'wb').write(d)
EOF
ASUSTOR_SYSROOT=$R6 ASUSTOR_BUTTON_DEV=$T/events.bin ASUSTOR_ONESHOT=1 timeout 10 bash "$BIN"/asustor-buttons 2>/dev/null; rc=$?
A=$R6/var/local/emhttp/plugins/asustor-hardware/action.log
check "buttons: short press logged with duration" "grep -q 'Button: copy short press (300 ms)' $A"
check "buttons: long press -> locate all bays" "grep -q 'copy long press -> locate' $A && [ \"\$(cat $R6/var/local/emhttp/plugins/asustor-hardware/locate.req)\" = '0 30' ]"
check "buttons: KEY_POWER ignored, exactly two actions" "[ \$(grep -c 'Button:' $A) -eq 2 ]"
check "buttons: buttons.json valid" "python3 -c 'import json,sys; json.load(open(sys.argv[1]))' $R6/var/local/emhttp/plugins/asustor-hardware/buttons.json"
printf 'copy_short=shutdown\n' > "$R6"/boot/config/plugins/asustor-hardware/leds.cfg; : > "$A"
ASUSTOR_SYSROOT=$R6 ASUSTOR_BUTTON_DEV=$T/events.bin ASUSTOR_ONESHOT=1 timeout 10 bash "$BIN"/asustor-buttons 2>/dev/null
check "buttons: unknown action (e.g. 'shutdown') is ignored, not executed" "grep -q \"unknown action 'shutdown'\" $A"
# a live event stream stays open after a press (the test above reads a file, where the end of the file hides any buffering)
mkfifo "$T/ev"; exec 5<>"$T/ev"
printf 'copy_short=log\n' > "$R6"/boot/config/plugins/asustor-hardware/leds.cfg; : > "$A"
ASUSTOR_SYSROOT=$R6 ASUSTOR_BUTTON_DEV=$T/ev bash "$BIN"/asustor-buttons 2>"$T/btn.err" & BP=$!
waitfor "grep -q 'asustor-buttons started' $T/btn.err"
head -c 96 "$T/events.bin" >&5            # one press and its release, 300 ms apart
waitfor "grep -q 'Button:' $A" 10
check "buttons: one press on a live event stream is acted on within a second" "[ \"\$(grep -c 'Button: copy short press (300 ms)' $A)\" = 1 ]"
kill $BP; wait $BP 2>/dev/null; exec 5>&-
check "buttons: TERM ends the daemon and its pid file" "! kill -0 $BP 2>/dev/null && [ ! -e $R6/var/run/asustor-buttons.pid ]"
# long_press_s written by hand: 08 is 8 seconds, a value that is no number of 1 to 30 is the default 3
presses() { printf 'copy_short=log\ncopy_long=log\nlong_press_s=%s\n' "$1" > "$R6"/boot/config/plugins/asustor-hardware/leds.cfg; : > "$A"
  ASUSTOR_SYSROOT=$R6 ASUSTOR_BUTTON_DEV=$T/events.bin ASUSTOR_ONESHOT=1 timeout 10 bash "$BIN"/asustor-buttons 2>"$T/btn2.err"; grep -o 'copy [a-z]* press ([0-9]* ms)' "$A" | paste -sd, -; }
check "buttons: long_press_s=08 -> 8 s: the 300 ms and the 3.7 s press are both short" "[ \"\$(presses 08)\" = 'copy short press (300 ms),copy short press (3700 ms)' ] && ! grep -q 'value too great' $T/btn2.err"
check "buttons: long_press_s=abc -> default 3 s: 300 ms short, 3.7 s long" "[ \"\$(presses abc)\" = 'copy short press (300 ms),copy long press (3700 ms)' ]"
check "buttons: long_press_s=0 and 99 -> default 3 s" "[ \"\$(presses 0)\" = 'copy short press (300 ms),copy long press (3700 ms)' ] && [ \"\$(presses 99)\" = 'copy short press (300 ms),copy long press (3700 ms)' ]"
check "buttons: long_press_s=5 -> 5 s: both short (control)" "[ \"\$(presses 5)\" = 'copy short press (300 ms),copy short press (3700 ms)' ]"

# ---------------------------------------------------------------- asustor-kmods
R7=$T/km; mkroot "$R7"; cp "$HERE"/src/usr/local/emhttp/plugins/asustor-hardware/kmods.manifest "$R7"/usr/local/emhttp/plugins/asustor-hardware/
out=$(ASUSTOR_SYSROOT=$R7 ASUSTOR_KVER=$KV bash "$BIN"/asustor-kmods status); rc=$?
check "kmods: build known for $KV" "[ $rc -eq 0 ] && grep -q 'build asustor-ledkeys-kmod-6.18.58_Unraid-x86_64-1.txz' <<<\"\$out\""
out=$(ASUSTOR_SYSROOT=$R7 ASUSTOR_KVER=$NEWKV bash "$BIN"/asustor-kmods install 2>&1); rc=$?
check "kmods: other kernel -> refuses (exit 3) with clear message, nothing cached" "[ $rc -eq 3 ] && grep -q 'No LED/button module build for kernel $NEWKV' <<<\"\$out\" && [ -z \"\$(ls $R7/boot/config/plugins/asustor-hardware/kmods 2>/dev/null)\" ]"
mkdir -p "$R7"/boot/config/plugins/asustor-hardware/kmods; echo junk > "$R7"/boot/config/plugins/asustor-hardware/kmods/asustor-ledkeys-kmod-6.18.58_Unraid-x86_64-1.txz
out=$(ASUSTOR_SYSROOT=$R7 ASUSTOR_KVER=$KV bash "$BIN"/asustor-kmods load 2>&1); rc=$?
check "kmods: corrupt cached package -> MD5 refusal (exit 5), file removed" "[ $rc -eq 5 ] && [ ! -f $R7/boot/config/plugins/asustor-hardware/kmods/asustor-ledkeys-kmod-6.18.58_Unraid-x86_64-1.txz ]"
cp "$HERE"/kmods/asustor-ledkeys-kmod-6.18.58_Unraid-x86_64-1.txz "$R7"/boot/config/plugins/asustor-hardware/kmods/
out=$(ASUSTOR_SYSROOT=$R7 ASUSTOR_KVER=$KV bash "$BIN"/asustor-kmods load 2>&1); rc=$?
check "kmods: good cached package -> installpkg + depmod + modprobe" "[ $rc -eq 0 ] && grep -q 'would run: installpkg' <<<\"\$out\" && grep -q 'would run: /sbin/modprobe leds-gpio' <<<\"\$out\""
out=$(ASUSTOR_SYSROOT=$R7 ASUSTOR_KVER=$KV bash "$BIN"/asustor-kmods load 2>&1 </dev/null); rm -f "$R7"/boot/config/plugins/asustor-hardware/kmods/*.txz
out=$(ASUSTOR_SYSROOT=$R7 ASUSTOR_KVER=$KV bash "$BIN"/asustor-kmods load 2>&1); rc=$?
check "kmods: boot-time load never downloads (exit 4 when not cached)" "[ $rc -eq 4 ]"
M=$(awk '$1=="6.18.58-Unraid"{print $3}' "$HERE"/src/usr/local/emhttp/plugins/asustor-hardware/kmods.manifest)
check "kmods: manifest MD5 matches kmods/ package" "[ \"\$(md5sum < $HERE/kmods/asustor-ledkeys-kmod-6.18.58_Unraid-x86_64-1.txz | cut -d' ' -f1)\" = $M ]"
check "kmods: package dirs 755 root, root entry drwxr-xr-x" "tar -tJvf $HERE/kmods/asustor-ledkeys-kmod-6.18.58_Unraid-x86_64-1.txz | awk 'NR==1&&\$1!=\"drwxr-xr-x\"{b=1} \$1~/^d/&&\$1!=\"drwxr-xr-x\"{b=1} \$2!=\"0/0\"{b=1} END{exit b}'"

check "kmods: package files 644, nothing group/world-writable" "! tar -tJvf $HERE/kmods/asustor-ledkeys-kmod-6.18.58_Unraid-x86_64-1.txz | awk '\$1!~/^d/ && \$1!=\"-rw-r--r--\"' | grep -q ."
# Every manifest line, not only the one above: the package exists in kmods/ with that MD5, is laid out as root
# 755/644 0/0, holds only lib/modules/<that kernel>/ (+ install/), and every module in it says vermagic=<that kernel>.
# A line added for a new kernel with a package built for another one would otherwise load nowhere.
while read -r mk mf mm; do
  case "$mk" in "#"*|""|url=*) continue ;; esac
  P=$HERE/kmods/$mf
  check "kmods: $mk: package in kmods/ with the manifest MD5" "[ -f $P ] && [ \"\$(md5sum < $P | cut -d' ' -f1)\" = $mm ]"
  check "kmods: $mk: dirs 755, files 644, all 0/0" "tar -tJvf $P | awk 'NR==1&&\$1!=\"drwxr-xr-x\"{b=1} \$1~/^d/&&\$1!=\"drwxr-xr-x\"{b=1} \$1~/^-/&&\$1!=\"-rw-r--r--\"{b=1} \$2!=\"0/0\"{b=1} END{exit b}'"
  check "kmods: $mk: only lib/modules/$mk/ and install/" "! tar -tJf $P | grep -vE '^\./\$|^\./install/|^\./lib/\$|^\./lib/modules/\$|^\./lib/modules/$mk/' | grep -q ."
  KX=$T/kx-$mk; mkdir -p "$KX"; tar -C "$KX" -xJf "$P"
  NK=0; BADV=""
  while IFS= read -r ko; do
    NK=$((NK+1)); v=$(xz -dc "$ko" | tr '\0' '\n' | sed -n 's/^vermagic=\([^ ]*\) .*/\1/p')
    [ "$v" = "$mk" ] || BADV="$BADV $(basename "$ko")=$v"
  done < <(find "$KX" -name '*.ko.xz')
  check "kmods: $mk: all $NK modules carry vermagic $mk (both drivers present)" "[ $NK -ge 2 ] && [ -z \"$BADV\" ] && [ -n \"\$(find $KX -name leds-gpio.ko.xz)\" ] && [ -n \"\$(find $KX -name gpio_keys_polled.ko.xz)\" ]"
done < "$HERE"/src/usr/local/emhttp/plugins/asustor-hardware/kmods.manifest
# Prefer the platform-driver package once it ships the modules (the Terebi42 PR): ours is not installed.
R8=$T/km2; mkroot "$R8"; cp "$HERE"/src/usr/local/emhttp/plugins/asustor-hardware/kmods.manifest "$R8"/usr/local/emhttp/plugins/asustor-hardware/
mkdir -p "$R8"/var/log/packages "$R8"/boot/config/plugins/asustor-hardware/kmods
cp "$HERE"/kmods/asustor-ledkeys-kmod-6.18.58_Unraid-x86_64-1.txz "$R8"/boot/config/plugins/asustor-hardware/kmods/
printf 'PACKAGE NAME: asustor_pfd-20990101-%s-1\nFILE LIST:\nlib/modules/%s/kernel/drivers/leds/leds-gpio.ko.xz\n' "$KV" "$KV" > "$R8"/var/log/packages/asustor_pfd-20990101-$KV-1
out=$(ASUSTOR_SYSROOT=$R8 ASUSTOR_KVER=$KV bash "$BIN"/asustor-kmods status 2>&1); rc=$?
check "kmods: platform package has leds-gpio only -> add-on still offered" "[ $rc -eq 0 ]"
printf 'lib/modules/%s/kernel/drivers/input/keyboard/gpio_keys_polled.ko.xz\n' "$KV" >> "$R8"/var/log/packages/asustor_pfd-20990101-$KV-1
out=$(ASUSTOR_SYSROOT=$R8 ASUSTOR_KVER=$KV bash "$BIN"/asustor-kmods status 2>&1); rc=$?
check "kmods: platform package provides both -> status says not needed (exit 6)" "[ $rc -eq 6 ] && grep -q 'provided by asustor_pfd-20990101' <<<\"\$out\""
out=$(ASUSTOR_SYSROOT=$R8 ASUSTOR_KVER=$KV bash "$BIN"/asustor-kmods load 2>&1); rc=$?
check "kmods: platform package provides both -> load modprobes theirs, never installpkg ours" "[ $rc -eq 0 ] && ! grep -q 'installpkg' <<<\"\$out\" && grep -q 'would run: /sbin/modprobe leds-gpio' <<<\"\$out\""
rm -f "$R8"/var/log/packages/*; echo "kernel/drivers/leds/leds-gpio.ko" > "$R8"/lib/modules/$KV/modules.builtin
echo "kernel/drivers/input/keyboard/gpio_keys_polled.ko" >> "$R8"/lib/modules/$KV/modules.builtin
out=$(ASUSTOR_SYSROOT=$R8 ASUSTOR_KVER=$KV bash "$BIN"/asustor-kmods install 2>&1); rc=$?
check "kmods: drivers built into the kernel -> nothing installed" "[ $rc -eq 0 ] && ! grep -q 'installpkg' <<<\"\$out\" && grep -q 'from kernel' <<<\"\$out\""
# a step that fails is reported: no "loaded" line, not exit 0 (ASUSTOR_RUN_FAIL: commands that fail in the fake root)
kmo() { ASUSTOR_SYSROOT=$1 ASUSTOR_KVER=$KV ASUSTOR_RUN_FAIL=$2 bash "$BIN"/asustor-kmods "$3" 2>&1; }
cp "$HERE"/kmods/asustor-ledkeys-kmod-6.18.58_Unraid-x86_64-1.txz "$R7"/boot/config/plugins/asustor-hardware/kmods/
out=$(kmo "$R7" 'installpkg' load); rc=$?
check "kmods: installpkg fails -> exit 7, says so, no 'loaded' line, no modprobe" "[ $rc -eq 7 ] && grep -q 'installpkg .* failed' <<<\"\$out\" && ! grep -q 'modules loaded' <<<\"\$out\" && ! grep -q 'would run: /sbin/modprobe' <<<\"\$out\""
out=$(kmo "$R7" 'modprobe gpio_keys_polled' load); rc=$?
check "kmods: one of the two drivers does not load -> exit 7, named, no 'loaded' line" "[ $rc -eq 7 ] && grep -q 'Not loaded on kernel $KV: gpio_keys_polled' <<<\"\$out\" && ! grep -q 'modules loaded' <<<\"\$out\""
out=$(kmo "$R7" 'modprobe ledtrig' load); rc=$?
check "kmods: only LED triggers fail to load -> warnings, still loaded (exit 0)" "[ $rc -eq 0 ] && [ \"\$(grep -c 'warning: modprobe ledtrig' <<<\"\$out\")\" = 3 ] && grep -q 'LED/button modules loaded for kernel $KV.' <<<\"\$out\""
rm -f "$R8"/lib/modules/$KV/modules.builtin
printf 'PACKAGE NAME: asustor_pfd-20990101-%s-1\nFILE LIST:\nlib/modules/%s/kernel/drivers/leds/leds-gpio.ko.xz\nlib/modules/%s/kernel/drivers/input/keyboard/gpio_keys_polled.ko.xz\n' "$KV" "$KV" "$KV" > "$R8"/var/log/packages/asustor_pfd-20990101-$KV-1
out=$(kmo "$R8" 'modprobe leds-gpio' load); rc=$?
check "kmods: another package's driver does not load -> exit 7, no 'Using' line" "[ $rc -eq 7 ] && grep -q 'Not loaded on kernel $KV: leds-gpio' <<<\"\$out\" && ! grep -q '^Using' <<<\"\$out\""
# remove: only with our package installed; modules of another provider stay loaded
out=$(kmo "$R8" '' remove); rc=$?
check "kmods remove: another provider, our package not installed -> nothing unloaded, nothing removed" "[ $rc -eq 0 ] && ! grep -q 'would run' <<<\"\$out\" && grep -q 'not installed; nothing was unloaded or removed' <<<\"\$out\""
mkdir -p "$R7"/var/log/packages
out=$(kmo "$R7" '' remove); rc=$?
check "kmods remove: no provider, our package not installed -> nothing unloaded, nothing removed" "[ $rc -eq 0 ] && ! grep -q 'would run' <<<\"\$out\" && grep -q 'not installed; nothing was unloaded or removed' <<<\"\$out\""
touch "$R7"/var/log/packages/asustor-ledkeys-kmod-6.18.58_Unraid-x86_64-1
out=$(kmo "$R7" '' remove); rc=$?
check "kmods remove: our package installed, no other provider -> modules unloaded, package removed (control)" \
  "[ $rc -eq 0 ] && grep -q 'would run: /sbin/rmmod leds_gpio' <<<\"\$out\" && grep -q 'would run: /sbin/rmmod gpio_keys_polled' <<<\"\$out\" && grep -q 'would run: removepkg asustor-ledkeys-kmod-6.18.58_Unraid-x86_64-1\$' <<<\"\$out\" && grep -qx 'LED/button modules removed.' <<<\"\$out\""
touch "$R8"/var/log/packages/asustor-ledkeys-kmod-6.18.58_Unraid-x86_64-1
out=$(kmo "$R8" '' remove); rc=$?
check "kmods remove: our package installed next to another provider -> package removed, modules stay loaded" \
  "[ $rc -eq 0 ] && ! grep -q 'rmmod' <<<\"\$out\" && grep -q 'would run: removepkg asustor-ledkeys-kmod-6.18.58_Unraid-x86_64-1\$' <<<\"\$out\" && grep -q 'stay loaded' <<<\"\$out\""

# ---------------------------------------------------------------- rc.asustor-hardware and asustor-lcd in a fake root
# Both take ASUSTOR_SYSROOT like the other scripts. Without it every path must be the server's own.
RC=$HERE/src/etc/rc.d/rc.asustor-hardware
vars() {                       # $1 script, $2 sysroot or "": the path variables the script would use
    env -u ASUSTOR_SYSROOT ${2:+ASUSTOR_SYSROOT=$2} bash -c 'eval "$(grep -E "^(R|[A-Z_]+)=\"(\\\$R/|\\\$\{ASUSTOR_SYSROOT)" "$0")"
        for v in LOGFILE LCD_BIN LCD_PID HWMON_BIN HWMON_PID LEDS_BIN LEDS_PID BUTTONS_BIN BUTTONS_PID LEDCFG CONFIG PIDFILE STATE; do
            [ -n "${!v:-}" ] && printf "%s=%s " "$v" "${!v}"; done' "$1"
}
WANT_RC="LOGFILE=/var/local/emhttp/plugins/asustor-hardware/action.log LCD_BIN=/usr/local/bin/asustor-lcd LCD_PID=/var/run/asustor-lcd.pid HWMON_BIN=/usr/local/bin/asustor-hwmon HWMON_PID=/var/run/asustor-hwmon.pid LEDS_BIN=/usr/local/bin/asustor-leds LEDS_PID=/var/run/asustor-leds.pid BUTTONS_BIN=/usr/local/bin/asustor-buttons BUTTONS_PID=/var/run/asustor-buttons.pid LEDCFG=/boot/config/plugins/asustor-hardware/leds.cfg "
WANT_LCD="CONFIG=/boot/config/plugins/asustor-hardware/lcd.ini PIDFILE=/var/run/asustor-lcd.pid STATE=/var/local/emhttp/plugins/asustor-hardware/lcd.json "
GOT_RC=$(vars "$RC" ""); GOT_LCD=$(vars "$BIN"/asustor-lcd "")
check "rc: without ASUSTOR_SYSROOT every path is the server's own" "[ \"\$GOT_RC\" = \"\$WANT_RC\" ]"
check "lcd: without ASUSTOR_SYSROOT every path is the server's own" "[ \"\$GOT_LCD\" = \"\$WANT_LCD\" ]"
GOT_RC=$(vars "$RC" /fake); GOT_LCD=$(vars "$BIN"/asustor-lcd /fake)
check "rc, lcd: with ASUSTOR_SYSROOT the same paths under it" "[ \"\$GOT_RC\" = \"\${WANT_RC//=\\//=/fake/}\" ] && [ \"\$GOT_LCD\" = \"\${WANT_LCD//=\\//=/fake/}\" ]"
# no other absolute path is left outside the prefix (the time-zone database, the port's default name and the kernel's own
# record of a running daemon, /proc/<pid>/cmdline, excepted)
LEFT=$(for f in "$RC" "$BIN"/asustor-lcd; do sed -e 's#[0-9]*>/dev/null##g' -e 's#"\$R"/#R/#g' "$f" | grep -nE '(^|[ "=(<>])/(var|usr|sys|boot|dev|proc|mnt|etc)/' | grep -vE '^[0-9]+: *#|/usr/share/zoneinfo/|cfg port /dev/ttyS1|Usage:|"/proc/\$1/cmdline"'; done)
check "rc, lcd: no absolute path outside the prefix" "[ -z \"\$LEFT\" ]"
TR=$(env -u ASUSTOR_SYSROOT bash -x "$RC" status 2>&1)   # read-only: looks at four pid files
check "rc: status without ASUSTOR_SYSROOT looks at /var/run" "grep -qE -- '(-f|cat) /var/run/asustor-lcd.pid' <<<\"\$TR\" && grep -qE -- '(-f|cat) /var/run/asustor-buttons.pid' <<<\"\$TR\""

R9=$T/rc; mkroot "$R9"; mkdir -p "$R9"/usr/local/bin "$R9"/var/log "$R9"/dev "$R9"/sys/class/hwmon/hwmon0
echo it8625 > "$R9"/sys/class/hwmon/hwmon0/name; echo 133 > "$R9"/sys/class/hwmon/hwmon0/pwm1; echo 1694 > "$R9"/sys/class/hwmon/hwmon0/fan1_input
cp "$BIN"/asustor-* "$R9"/usr/local/bin/; chmod 755 "$R9"/usr/local/bin/asustor-*
cp "$HERE"/src/usr/local/emhttp/plugins/asustor-hardware/kmods.manifest "$R9"/usr/local/emhttp/plugins/asustor-hardware/
rcx() { ASUSTOR_SYSROOT=$R9 setsid -w bash "$RC" "$@" 2>&1; }   # own session, as when Unraid's plugin manager or the page runs it
ALOG=$R9/var/local/emhttp/plugins/asustor-hardware/action.log
serial() {                     # $1 root: a pseudo terminal stands in for the LCD's serial port; what the daemon sends lands in $2
    python3 -I - "$1/dev/ttyS1" "$2" <<'EOF' &
import os, select, signal, sys
m, s = os.openpty()
os.symlink(os.ttyname(s), sys.argv[1])
out = open(sys.argv[2], 'wb', buffering=0)
signal.signal(signal.SIGTERM, lambda *a: sys.exit(0))
while True:
    if select.select([m], [], [], 0.2)[0]: out.write(os.read(m, 4096))
EOF
    SERIAL_PID=$!; local i; for i in $(seq 50); do [ -e "$1/dev/ttyS1" ] && break; sleep 0.1; done
}
frame() {                      # $1 capture file, $2 line (0/1), $3 text: is that 16-character line in what was sent?
    python3 -I - "$1" "$2" "$3" <<'EOF'
import sys
text = sys.argv[3].ljust(16)[:16].encode()
msg = bytes([0xF0, 18, 0x27, int(sys.argv[2]), 0]) + text
sys.exit(0 if msg + bytes([sum(msg) & 0xFF]) in open(sys.argv[1], 'rb').read() else 1)
EOF
}
printf '[lcd]\nenabled = true\nport = /dev/ttyS1\ncycle_interval = 30\nscreens = array\n' > "$R9"/boot/config/plugins/asustor-hardware/lcd.ini
serial "$R9" "$T/lcd.bytes"
ASUSTOR_SYSROOT=$R9 "$R9"/usr/local/bin/asustor-lcd 2>"$T/lcd.err" & LCDP=$!
waitfor "[ -s $R9/var/local/emhttp/plugins/asustor-hardware/lcd.json ]"
check "lcd: runs in the fake root (pid file and lcd.json there, array state from its var.ini)" "[ \"\$(cat $R9/var/run/asustor-lcd.pid)\" = $LCDP ] && grep -q '\"line2\": \"Started\"' $R9/var/local/emhttp/plugins/asustor-hardware/lcd.json"
kill $LCDP; wait $LCDP; rc=$?
check "lcd: both lines go to the serial port as 16-character frames" "frame $T/lcd.bytes 0 'Array Status:' && frame $T/lcd.bytes 1 'Started'"
check "lcd: TERM says goodbye on the panel, removes the pid file, exit 0" "[ $rc -eq 0 ] && frame $T/lcd.bytes 1 'Shutting down...' && [ ! -e $R9/var/run/asustor-lcd.pid ]"
# a text longer than the panel's 16 characters: the page's preview (lcd.json) holds what the panel shows, not more
sed -i 's/^mdState=.*/mdState="ERROR:TOO_MANY_MISSING_DISKS"/' "$R9"/var/local/emhttp/var.ini; rm -f "$R9"/var/local/emhttp/plugins/asustor-hardware/lcd.json
ASUSTOR_SYSROOT=$R9 "$R9"/usr/local/bin/asustor-lcd 2>>"$T/lcd.err" & LCDP=$!
waitfor "[ -s $R9/var/local/emhttp/plugins/asustor-hardware/lcd.json ]"
check "lcd: a state text of 28 characters is in lcd.json as the panel shows it (ERROR:TOO_MANY_M)" "frame $T/lcd.bytes 1 'ERROR:TOO_MANY_M' && grep -q '\"line2\": \"ERROR:TOO_MANY_M\"' $R9/var/local/emhttp/plugins/asustor-hardware/lcd.json"
kill $LCDP; wait $LCDP; sed -i 's/^mdState=.*/mdState="STARTED"/' "$R9"/var/local/emhttp/var.ini
kill $SERIAL_PID; wait $SERIAL_PID 2>/dev/null; rm -f "$R9"/dev/ttyS1
out=$(rcx status)
check "rc: status in the fake root: nothing runs" "[ \"\$(grep -c ': stopped' <<<\"\$out\")\" = 4 ]"

# ---------------------------------------------------------------- pid files: a number is our daemon only while that process is the daemon
# A pid file can outlive its daemon and the kernel hands the number to another process or thread. Decoys stand in for those.
DEC=(); trap 'kill "${DEC[@]}" 2>/dev/null; ASUSTOR_SYSROOT=$R9 bash "$RC" stop >/dev/null 2>&1; rm -rf "$T"' EXIT
PF() { echo "$R9/var/run/asustor-$1.pid"; }
up() { kill -0 "$1" 2>/dev/null; }
real() { pgrep -o -f "^/bin/bash $R9/usr/local/bin/asustor-$1\$"; }   # the daemon's own PID (-o: not a helper it forked)
sleep 300 & D1=$!; DEC+=("$D1")
for d in lcd hwmon leds buttons; do echo $D1 > "$(PF $d)"; done
out=$(rcx status)
check "rc status: another process's number in all four pid files -> all stopped" "[ \"\$(grep -c ': stopped' <<<\"\$out\")\" = 4 ]"
out=$(rcx restart_leds); waitfor "[ -n \"\$(real leds)\" ]"
check "rc restart_leds: the other process is not signalled" "up $D1 && ! grep -q 'Stopping' <<<\"\$out\""
check "rc restart_leds: the LED daemon is started, its own number in the pid file" "[ -n \"\$(real leds)\" ] && [ \"\$(cat \$(PF leds))\" = \"\$(real leds)\" ]"
waitfor "[ -z \"\$(real buttons)\" ]"
check "buttons: no key device -> exits and leaves no pid file" "[ ! -e \$(PF buttons) ]"
serial "$R9" "$T/lcd2.bytes"
out=$(rcx start; echo "exit $?")
check "rc start: another process's number in the lcd and hwmon pid files -> both daemons are started" \
  "! grep -qE 'asustor-(lcd|hwmon) already running' <<<\"\$out\" && [ -n \"\$(real lcd)\" ] && [ -n \"\$(real hwmon)\" ] && up $D1"
out=$(rcx status)
check "rc status: running daemons are reported with their own numbers" \
  "grep -qx \"lcd: running (PID \$(real lcd))\" <<<\"\$out\" && grep -qx \"hwmon: running (PID \$(real hwmon))\" <<<\"\$out\" && grep -qx \"leds: running (PID \$(real leds))\" <<<\"\$out\" && grep -qx 'buttons: stopped' <<<\"\$out\""
if command -v php >/dev/null; then
    PC=$T/plug; cp -r "$HERE"/src/usr/local/emhttp/plugins/asustor-hardware "$PC"; mkdir -p "$PC/kit"; cp "$HERE"/kit/runtime/drivemap/*.php "$PC/kit/"
    running() { php -r 'require $argv[1]; exit(acs_daemon_running($argv[2], $argv[3]) ? 0 : 1);' "$PC/include/acs.php" "$1" "$2"; }
    echo $D1 > "$T/other.pid"; : > "$T/empty.pid"; echo 0 > "$T/zero.pid"
    check "page: the LED daemon's pid file -> running" "running \$(PF leds) $R9/usr/local/bin/asustor-leds"
    check "page: another process's number, an empty pid file, 0, no file -> not running" \
      "! running $T/other.pid $R9/usr/local/bin/asustor-leds && ! running $T/empty.pid $R9/usr/local/bin/asustor-leds && ! running $T/zero.pid $R9/usr/local/bin/asustor-leds && ! running $T/none.pid $R9/usr/local/bin/asustor-leds"
    grep -q 'posix_kill' "$HERE"/src/usr/local/emhttp/plugins/asustor-hardware/include/ajax.php && bad "page: ajax.php still asks only whether the number is alive" || ok "page: every running answer of ajax.php goes through the daemon check"
    screens() { php -r 'require $argv[1]; $r = acs_lcd_screens($argv[2]); echo $r === null ? "refused" : $r;' "$PC/include/acs.php" "$1"; }
    check "page: an empty LCD screen list is refused, a list is kept (stray characters and empty items dropped)" \
      "[ \"\$(screens '')\" = refused ] && [ \"\$(screens ' ,; ')\" = refused ] && [ \"\$(screens 'hostname,ip')\" = hostname,ip ] && [ \"\$(screens 'hostname,,ip;x')\" = hostname,ipx ]"
    grep -qF "acs_lcd_screens((string)\$_POST['screens']) === null) { echo json_encode(['error'" "$HERE"/src/usr/local/emhttp/plugins/asustor-hardware/include/ajax.php && ok "page: saveLcdConfig answers an error for an empty screen list before it writes" || bad "page: saveLcdConfig does not refuse an empty screen list"
fi
# a thread id is a number from the same space: the buttons pid file names a thread of another process
python3 -I -c 'import threading, time, sys
def f():
    open(sys.argv[1], "w").write(str(threading.get_native_id())); time.sleep(300)
threading.Thread(target=f, daemon=True).start(); time.sleep(300)' "$T/tid" & TP=$!; DEC+=("$TP")
waitfor "[ -s $T/tid ]"; cat "$T/tid" > "$(PF buttons)"; OLDLEDS=$(real leds)
out=$(rcx restart_leds); waitfor "[ -n \"\$(real leds)\" ]"
check "rc restart_leds: a thread id of another process in a pid file -> that process is not signalled" "up $TP && [ \"\$(cat $T/tid)\" != $TP ]"
check "rc restart_leds: our own LED daemon IS stopped and started again (control)" "grep -q \"Stopping asustor-leds (PID $OLDLEDS)\" <<<\"\$out\" && ! up $OLDLEDS && [ -n \"\$(real leds)\" ] && [ \"\$(real leds)\" != $OLDLEDS ]"
# processes that only carry the daemon's name in their arguments: a tail on its log, another script given its path
tail -f "$R9"/var/log/asustor-lcd.log >/dev/null 2>&1 & P1=$!; DEC+=("$P1")
# (it waits in a read, not in a child process: a child would stay behind for five minutes when the script is ended)
mkfifo "$T/other.f"; printf '#!/bin/bash\nread -r -t 300 _ <> "%s"\n' "$T/other.f" > "$T/other.sh"; /bin/bash "$T/other.sh" "$R9"/usr/local/bin/asustor-buttons & P2=$!; DEC+=("$P2")
LCDREAL=$(real lcd); echo $P1 > "$(PF lcd)"; echo $P2 > "$(PF buttons)"
out=$(rcx stop; echo "exit $?")
check "rc stop: processes that only name a daemon in their arguments are not signalled" "up $P1 && up $P2 && up $D1 && up $TP"
check "rc stop: every daemon of ours is stopped, the LCD daemon found without its pid file, pid files gone" \
  "grep -q \"Stopping stray asustor-lcd (PID $LCDREAL)\" <<<\"\$out\" && [ -z \"\$(real lcd)\$(real hwmon)\$(real leds)\$(real buttons)\" ] && [ -z \"\$(ls $R9/var/run/ | grep '\\.pid\$')\" ]"
for v in '' abc 0 '12 34'; do
    printf '%s\n' "$v" > "$(PF lcd)"
    out=$(rcx status; rcx stop_lcd; echo "exit $?")
    check "rc: pid file holding '$v' -> stopped, nothing signalled" "grep -qx 'lcd: stopped' <<<\"\$out\" && ! grep -q 'Stopping' <<<\"\$out\" && grep -qx 'exit 0' <<<\"\$out\""
done
# a start that ends at once: no pid file stays; switched off is not a failed start, a missing port still is
sed -i 's/^enabled = true/enabled = false/' "$R9"/boot/config/plugins/asustor-hardware/lcd.ini; : > "$ALOG"
out=$(rcx start_lcd; echo "exit $?")
check "lcd switched off in its settings: rc says not started, no error, no pid file" \
  "grep -q 'asustor-lcd not started: LCD disabled in config.' <<<\"\$out\" && ! grep -q ERROR <<<\"\$out\" && ! grep -q 'failed to start' $ALOG && grep -qx 'exit 0' <<<\"\$out\" && [ ! -e \$(PF lcd) ]"
sed -i 's/^enabled = false/enabled = true/' "$R9"/boot/config/plugins/asustor-hardware/lcd.ini
kill $SERIAL_PID; wait $SERIAL_PID 2>/dev/null; rm -f "$R9"/dev/ttyS1
out=$(rcx start_lcd; echo "exit $?")
check "lcd port missing: still reported as a failed start, and no pid file stays" "grep -q 'ERROR: asustor-lcd exited right after start' <<<\"\$out\" && grep -q 'failed to start: Serial port' $ALOG && [ ! -e \$(PF lcd) ]"
echo $D1 > "$(PF lcd)"; ASUSTOR_SYSROOT=$R9 "$R9"/usr/local/bin/asustor-lcd 2>/dev/null
check "lcd started by hand with another process's number in its pid file: that process is not signalled" "up $D1"
kill "${DEC[@]}" 2>/dev/null; wait "${DEC[@]}" 2>/dev/null

# ---------------------------------------------------------------- rc start: when the add-on is loaded
kcfg() { printf '%s\n' "$1" > "$R9"/boot/config/plugins/asustor-hardware/leds.cfg; }
addon() { local m; mkdir -p "$R9"/sys/module/leds_gpio "$R9"/sys/module/gpio_keys_polled; for m in $1; do rm -rf "$R9"/sys/module/$m; done; kcfg "$2"; out=$(ASUSTOR_KVER=$KV rcx start); rcx stop >/dev/null; }   # $1 drivers not loaded, $2 the leds.cfg line
asked() { grep -q 'would run: /sbin/modprobe gpio_keys_polled' <<<"$out"; }      # rc called asustor-kmods load
mkdir -p "$R9"/boot/config/plugins/asustor-hardware/kmods; cp "$HERE"/kmods/asustor-ledkeys-kmod-6.18.58_Unraid-x86_64-1.txz "$R9"/boot/config/plugins/asustor-hardware/kmods/
sed -i 's/^enabled = true/enabled = false/' "$R9"/boot/config/plugins/asustor-hardware/lcd.ini
addon gpio_keys_polled 'kmods=yes'
check "rc start: add-on enabled, only leds_gpio loaded -> the add-on is loaded (the buttons need gpio_keys_polled)" asked
addon leds_gpio 'kmods=yes'
check "rc start: add-on enabled, only gpio_keys_polled loaded -> the add-on is loaded" asked
addon '' 'kmods=yes'
check "rc start: both drivers loaded -> nothing is loaded again" "! asked"
addon 'leds_gpio gpio_keys_polled' 'kmods="yes"'
check "rc start: kmods=\"yes\" (quotes written by hand) is enabled, as the driver check reads it" asked
out=$(ASUSTOR_SYSROOT=$R9 ASUSTOR_KVER=$KV bash "$BIN"/asustor-drivercheck; cat "$R9"/var/local/emhttp/plugins/asustor-hardware/drivers.json)
check "drivercheck reads the same line as enabled (add-on enabled but not loaded)" "grep -q 'add-on' <<<\"\$out\""
addon 'leds_gpio gpio_keys_polled' $'kmods=yes\r'
check "rc start: kmods=yes in a leds.cfg with Windows line ends is enabled, as it always was" asked
addon 'leds_gpio gpio_keys_polled' 'kmods=yesterday'
check "rc start: kmods=yesterday is not enabled" "! asked"
addon 'leds_gpio gpio_keys_polled' 'kmods=no'
check "rc start: kmods=no -> the add-on is not loaded (control)" "! asked"

# ---------------------------------------------------------------- rc start/stop/restart: what failed is in the log line and the exit status
mkdir -p "$R9"/sys/module/leds_gpio "$R9"/sys/module/gpio_keys_polled; : > "$ALOG"
out=$(rcx start; echo "exit $?")
check "rc start: all well -> 'Services started' in the Action Log, exit 0 (control)" "grep -q '\] Services started\$' $ALOG && grep -qx 'exit 0' <<<\"\$out\""
out=$(rcx stop; echo "exit $?")
check "rc stop: all well -> 'Services stopped', exit 0 (control)" "grep -q '\] Services stopped\$' $ALOG && grep -qx 'exit 0' <<<\"\$out\""
sed -i 's/^enabled = false/enabled = true/' "$R9"/boot/config/plugins/asustor-hardware/lcd.ini; : > "$ALOG"      # the port is gone: the LCD daemon cannot start
out=$(rcx start; echo "exit $?")
check "rc start: the LCD daemon does not start -> the log line names it, exit 1, the other daemons run" \
  "grep -q '\] Services started, except: asustor-lcd\$' $ALOG && ! grep -q '\] Services started\$' $ALOG && grep -qx 'exit 1' <<<\"\$out\" && [ -n \"\$(real hwmon)\" ] && [ -n \"\$(real leds)\" ]"
: > "$ALOG"; out=$(rcx restart; echo "exit $?")
check "rc restart: the same -> 'Services restarted, except: asustor-lcd', exit 1" "grep -q '\] Services restarted, except: asustor-lcd\$' $ALOG && ! grep -q '\] Services restarted\$' $ALOG && grep -qx 'exit 1' <<<\"\$out\""
rcx stop >/dev/null
sed -i 's/^enabled = true/enabled = false/' "$R9"/boot/config/plugins/asustor-hardware/lcd.ini; rm -rf "$R9"/sys/module/gpio_keys_polled; kcfg 'kmods=yes'; : > "$ALOG"
out=$(ASUSTOR_KVER=$KV ASUSTOR_RUN_FAIL='modprobe gpio_keys_polled' rcx start; echo "exit $?"); rcx stop >/dev/null
check "rc start: the add-on does not load -> the log line names it, exit 1" "grep -q '\] Services started, except: kmods\$' $ALOG && grep -q 'kmods: Not loaded on kernel' $ALOG && grep -qx 'exit 1' <<<\"\$out\""

# ---------------------------------------------------------------- rc start: only a start that has ended is waited for
# a pgrep that finds nothing (stand-in) while the hardware monitor is alive: rc comes back and says so, it does not wait for the daemon to end
mkdir -p "$T/nopgrep"; printf '#!/bin/bash\nexit 1\n' > "$T/nopgrep/pgrep"; chmod 755 "$T/nopgrep/pgrep"; kcfg 'kmods=no'
PATH=$T/nopgrep:$PATH ASUSTOR_SYSROOT=$R9 timeout 20 setsid -w bash "$RC" start > "$T/nopgrep.out" 2>&1; rc=$?
check "rc start: a daemon that is alive but not found by pgrep does not hold rc up (exit 1 and the error line, as before)" "[ $rc -eq 1 ] && grep -q 'ERROR: asustor-hwmon exited right after start' $T/nopgrep.out && [ -n \"\$(real hwmon)\" ]"
rcx stop >/dev/null

# ---------------------------------------------------------------- rc stop: a number from the process scan is checked before it is signalled
# a pgrep that names another process (stand-in): stop must not signal it, and must not call it a stray daemon
sleep 300 & SD=$!; DEC+=("$SD")
mkdir -p "$T/otherpgrep"; printf '#!/bin/bash\necho %s\n' "$SD" > "$T/otherpgrep/pgrep"; chmod 755 "$T/otherpgrep/pgrep"
PATH=$T/otherpgrep:$PATH ASUSTOR_SYSROOT=$R9 timeout 60 bash "$RC" stop > "$T/otherpgrep.out" 2>&1
check "rc stop: a number the process scan returns for another process is not signalled" "up $SD && ! grep -q 'Stopping stray' $T/otherpgrep.out"
kill $SD 2>/dev/null; wait $SD 2>/dev/null

[ $fail -eq 0 ] && echo "test-leds: all passed" || { echo "test-leds: FAILED"; exit 1; }
