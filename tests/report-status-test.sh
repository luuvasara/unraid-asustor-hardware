#!/bin/bash
# report-status-test.sh - report.php reads the collector's exit status (2026.12.11): a run that failed or was stopped by
# the 90 s timeout is marked in the report text, a clean run is not. Before, shell_exec() gave both as a complete report.
# A copy of the plugin (kit staged as the package lays it out) with a stub collector, run with PHP CLI.
#   PHP=php8.2 tests/report-status-test.sh     (default: php)
set -u
HERE=$(cd "$(dirname "$0")/.." && pwd)
PHP=${PHP:-php}
P=$HERE/src/usr/local/emhttp/plugins/asustor-hardware
W=$HERE/tests/.work/report-status
rm -rf "$W"; mkdir -p "$W/root"
cp -r "$P" "$W/plug"; mkdir -p "$W/plug/kit"; cp "$HERE"/kit/runtime/drivemap/*.php "$W/plug/kit/"
fail=0; ok() { echo "ok   $*"; }; bad() { echo "FAIL $*"; fail=1; }
for c in 0 3 124; do
  printf '#!/bin/bash\necho "### stub section"\necho "stub line"\nexit %s\n' "$c" >"$W/plug/scripts/ac-report"
  J=$(DRIVEMAP_ROOT=$W/root "$PHP" -r '$_SERVER["REQUEST_METHOD"]="POST"; $_POST=["action"=>"collect"]; require $argv[1];' "$W/plug/include/report.php" 2>&1)
  T=$("$PHP" -r '$j = json_decode($argv[1], true); echo is_array($j) && ($j["ok"] ?? false) === true ? $j["text"] : "NOT OK: " . substr($argv[1], 0, 300);' "$J")
  grep -q '^stub line$' <<<"$T" || { bad "collector exit $c: the stub's output is missing: ${T:0:300}"; continue; }
  case $c in
    0)   grep -q 'collector incomplete' <<<"$T" && bad "exit 0 marked incomplete" || ok "exit 0: the report is not marked" ;;
    3)   grep -q '^### collector incomplete: exit status 3; ' <<<"$T" && ok "exit 3: marked with the exit status" || bad "exit 3 not marked: ${T:0:300}" ;;
    124) grep -q '^### collector incomplete: stopped after 90 s (timeout); ' <<<"$T" && ok "exit 124: marked as the timeout" || bad "exit 124 not marked: ${T:0:300}" ;;
  esac
done
rm -rf "$W"
[ $fail = 0 ] && echo "report-status: ALL PASSED ($("$PHP" -r 'echo PHP_VERSION;'))" || echo "report-status: FAILED"
exit $fail
