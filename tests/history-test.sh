#!/bin/bash
# history-test.sh - the History tab's endpoint tells a fan at 0 from "no reading" (2026.12.12a). asustor-hwmon marks its chart
# rows with a sixth field "2": in those an empty field is "no reading" and 0 is a value. Rows without the mark come from
# older versions, which wrote 0 for both, and are read as they always were. PHP CLI on a copy of the plugin (kit staged as
# the package lays it out), example values only.
#   PHP=php8.2 tests/history-test.sh     (default: php)
set -u
HERE=$(cd "$(dirname "$0")/.." && pwd)
PHP=${PHP:-php}
P=$HERE/src/usr/local/emhttp/plugins/asustor-hardware
W=$HERE/tests/.work/history
rm -rf "$W"; mkdir -p "$W/root/var/local/emhttp/plugins/asustor-hardware"
cp -r "$P" "$W/plug"; mkdir -p "$W/plug/kit"; cp "$HERE"/kit/runtime/drivemap/*.php "$W/plug/kit/"
fail=0; ok() { echo "ok   $*"; }; bad() { echo "FAIL $*"; fail=1; }
CSV=$W/root/var/local/emhttp/plugins/asustor-hardware/hwmon-history.csv
now=$(date +%s)
ask() { DRIVEMAP_ROOT=$W/root "$PHP" -r '$_SERVER["REQUEST_METHOD"]="POST"; $_POST=["action"=>"history","range"=>"3600"]; require $argv[1];' "$W/plug/include/history.php" 2>&1; }
col() { "$PHP" -r '$j = json_decode($argv[1], true); echo is_array($j) && ($j["ok"] ?? false) === true ? json_encode($j[$argv[2]]) : "NOT OK: " . substr($argv[1], 0, 200);' "$1" "$2"; }
is() { local got; got=$(col "$J" "$1"); [ "$got" = "$2" ] && ok "$3" || bad "$3: $1 = $got, expected $2"; }

# rows as this version writes them: fan running, fan stopped, no fan reading, PWM 0, no PWM reading
printf '%s\n' "$((now-150)),133,52,41,1694,2" "$((now-120)),133,52,41,0,2" "$((now-90)),133,52,41,,2" "$((now-60)),0,52,41,1200,2" "$((now-30)),,0,0,1694,2" >"$CSV"
J=$(ask)
is rpm '[1694,0,null,1200,1694]' "marked rows: a stopped fan is 0 RPM, an empty field is no reading"
is pwm '[52,52,52,0,null]' "marked rows: PWM 0 is 0 %, an empty field is no reading"
is cpu '[52,52,52,52,null]' "marked rows: temperatures as before (0 is no reading)"
# a file written by the versions before this one: 0 stood for a stopped fan and for no reading alike; read as before
printf '%s\n' "$((now-90)),133,52,41,1694" "$((now-60)),133,52,41,0" "$((now-30)),0,0,0,1694" >"$CSV"
J=$(ask)
is rpm '[1694,null,1694]' "rows of older versions: RPM 0 stays no reading"
is pwm '[52,52,0]' "rows of older versions: PWM as before"
is cpu '[52,52,null]' "rows of older versions: temperatures as before"
is drv '[41,41,null]' "rows of older versions: drive temperatures as before"
# the chart file right after an update holds both kinds: each row is read by its own form
printf '%s\n' "$((now-90)),133,52,41,0" "$((now-60)),133,52,41,0,2" "$((now-30)),133,52,41,,2" >"$CSV"
J=$(ask)
is rpm '[null,0,null]' "old and marked rows in one file: each by its own form"
rm -rf "$W"
[ $fail = 0 ] && echo "history: ALL PASSED ($("$PHP" -r 'echo PHP_VERSION;'))" || echo "history: FAILED"
exit $fail
