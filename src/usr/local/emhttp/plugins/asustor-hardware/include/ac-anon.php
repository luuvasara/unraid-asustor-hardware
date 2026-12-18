<?php
/* ac-anon.php - anonymiser for the hardware report of asustor-hardware (the same rules as the QNAP and Synology Hardware plugins').
 * Replaces identifying values with stable placeholders: the same value gets the same placeholder everywhere in one report
 * (<serial-1>, <mac-1>, <wwn-1>, <uuid-1>, <partuuid-1>, <label-1>, <host-1>, <ip-1>, <ipv6-1>, <user-1>).
 * Two passes:
 *   1. known values read from this server (acs_anon_known): disk serials and WWNs from Unraid's disk ids (disks.ini,
 *      devs.ini: flash and every disk; acs_anon_id_parts) and from sysfs (NVMe: device/serial; SATA and SAS drives have no such attribute, their serial is in
 *      SCSI VPD page 0x80, device/vpd_pg80) and udev's database (/run/udev/data: ID_SERIAL_SHORT, ID_SERIAL, ID_SCSI_SERIAL),
 *      USB serials (/sys/bus/usb/devices/<dev>/serial, root hubs excepted), DMI serials and UUID,
 *      the hostname, the users of /etc/passwd with uid >= 1000, filesystem labels (by-label);
 *   2. patterns, for anything not known in advance: MAC addresses, WWNs (0x5 + 15 hex, naa./wwn- forms, smartctl "LU WWN"), UUIDs,
 *      MBR PARTUUIDs (8 hex-2 hex), LABEL=/UUID=/PARTUUID= values, IPv4 and IPv6 addresses, and serial-number fields
 *      ("Serial Number:", "SerialNumber:", "serial=", "SN=", "product_serial:" ...).
 * Tests: tests/report-test.php plants values of every kind and checks that none survives. */

function acs_read(string $f): string { $v = @file_get_contents($f); return $v === false ? '' : trim($v); }
function acs_lines(string $f): array { return @file($f, FILE_IGNORE_NEW_LINES | FILE_SKIP_EMPTY_LINES) ?: []; }

/* What one of Unraid's disk ids gives away: [serials, wwns]. An id is "<model>_<serial>"; some drives have their WWN after
 * it ("_3" and 16 hex digits), USB ids end in "-0:0" (LUN). ex. "ST8000VN004-2M2101_ZPV0EXAMP2_35000c500e0a1b2c3": serial
 * ZPV0EXAMP2, not the WWN at the end. An id that does not split that way (no "_", or nothing of at least six characters
 * where the serial should be) is returned whole, so it is masked in one piece instead of staying readable. */
function acs_anon_id_parts(string $id): array {
  $whole = $id;
  $id = preg_replace('/-\d+:\d+$/', '', $id);                 // USB ids end in "-0:0" (LUN)
  $p = explode('_', $id); $wwn = [];
  if (count($p) > 1 && preg_match('/^3[0-9a-f]{16}$/i', end($p))) $wwn[] = array_pop($p);
  $s = count($p) > 1 ? end($p) : '';
  return [strlen($s) >= 6 ? [$s] : [$whole, $id], $wwn];
}

function acs_anon_known(array $p): array {
  $k = ['serial' => [], 'wwn' => [], 'host' => [], 'user' => [], 'label' => [], 'uuid' => []];
  foreach ([$p['disks_ini'], $p['devs_ini']] as $f) {
    $ini = is_readable($f) ? @parse_ini_file($f, true, INI_SCANNER_RAW) : false;
    if (!is_array($ini)) continue;
    foreach ($ini as $d) {
      $id = is_array($d) ? (string)($d['id'] ?? '') : '';
      if ($id === '') continue;
      [$s, $w] = acs_anon_id_parts($id);
      foreach ($s as $v) $k['serial'][] = $v;
      foreach ($w as $v) $k['wwn'][] = $v;
    }
  }
  foreach (glob(($p['usbdev'] ?? '/sys/bus/usb/devices') . '/*/serial') ?: [] as $f) {
    $v = acs_read($f);
    if ($v !== '' && !preg_match('/^[0-9a-f]{4}:[0-9a-f]{2}:[0-9a-f]{2}\.[0-7]$/', $v)) $k['serial'][] = $v;   // a root hub's "serial" is its PCI address
  }
  $dmi = $p['dmi'] ?? '/sys/class/dmi/id';
  foreach (['product_serial', 'board_serial', 'chassis_serial'] as $f) $k['serial'][] = acs_read("$dmi/$f");
  $k['uuid'][] = acs_read("$dmi/product_uuid");
  foreach (glob(($p['block'] ?? '/sys/block') . '/*/device/serial') ?: [] as $f) $k['serial'][] = acs_read($f);
  // SATA/SAS: VPD page 0x80 = peripheral byte, page code 0x80, 2-byte length, the serial (padded with blanks)
  foreach (glob(($p['block'] ?? '/sys/block') . '/*/device/vpd_pg80') ?: [] as $f) {
    $v = @file_get_contents($f, false, null, 0, 512);
    if (is_string($v) && strlen($v) > 4 && ord($v[1]) === 0x80) $k['serial'][] = trim(substr($v, 4, unpack('n', substr($v, 2, 2))[1]), " \0\t\r\n");
  }
  // udev's database of every block device: the serial alone and with the model in front (as in the by-id links)
  foreach (glob(($p['udevdata'] ?? '/run/udev/data') . '/b*') ?: [] as $f)
    foreach (acs_lines($f) as $l) if (preg_match('/^E:ID_(SERIAL_SHORT|SERIAL|SCSI_SERIAL)=(.+)$/', $l, $m)) $k['serial'][] = $m[2];
  foreach (glob(($p['block'] ?? '/sys/block') . '/*/device/wwid') ?: [] as $f) if (preg_match('/\s(\S{6,})\s*$/', acs_read($f), $m)) $k['serial'][] = $m[1];
  $k['host'][] = (string)gethostname();
  $k['host'][] = acs_read($p['hostname'] ?? '/etc/hostname');
  foreach (acs_lines($p['passwd'] ?? '/etc/passwd') as $l) {
    $x = explode(':', $l);
    if (count($x) >= 3 && ctype_digit($x[2]) && (int)$x[2] >= 1000 && (int)$x[2] < 65534) $k['user'][] = $x[0];
  }
  foreach (glob(($p['bylabel'] ?? '/dev/disk/by-label') . '/*') ?: [] as $f) $k['label'][] = stripcslashes(basename($f));   // udev escapes as \x20
  // serials and UUIDs are matched anywhere (they sit inside ids like WDC_..._<serial>), so very short ones are left to the patterns
  foreach ($k as $c => $l) $k[$c] = array_values(array_unique(array_filter(array_map('trim', $l), fn($v) => strlen($v) >= (in_array($c, ['serial', 'uuid'], true) ? 6 : 2))));
  return $k;
}

/* [$text, $counts]; $known as acs_anon_known() returns it */
function acs_anonymise(string $t, array $known): array {
  $map = []; $n = [];
  $ph = function (string $cat, string $v) use (&$map, &$n): string {
    $key = $cat . "\0" . strtolower($v);
    if (!isset($map[$key])) { $n[$cat] = ($n[$cat] ?? 0) + 1; $map[$key] = "<$cat-{$n[$cat]}>"; }
    return $map[$key];
  };
  // 1. known values, longest first (a serial that contains another is replaced whole)
  $all = [];
  foreach ($known as $cat => $vals) foreach ($vals as $v) $all[] = [$cat, $v];
  usort($all, fn($a, $b) => strlen($b[1]) <=> strlen($a[1]));
  foreach ($all as [$cat, $v]) {
    $q = preg_quote($v, '/');
    $re = in_array($cat, ['host', 'user', 'label'], true) ? '/(?<![A-Za-z0-9_.-])' . $q . '(?![A-Za-z0-9_-])/' . ($cat === 'host' ? 'i' : '') : '/' . $q . '/i';
    $t = preg_replace_callback($re, fn($m) => $ph($cat, $v), $t);
  }
  // 2. patterns
  $P = [
    // serial-number fields: whatever follows the field name, up to the end of the token
    ['serial', '/((?:Serial[ _]?Number|SerialNumber|Serial No\.?|iSerial(?:\s+\d+)?|product_serial|board_serial|chassis_serial|serial|SN)\s*[:=]\s*)(?!<)([A-Za-z0-9][A-Za-z0-9._\/-]{2,63})/i', 2],
    ['wwn',  '/LU WWN Device Id:\s*([0-9a-f]\s[0-9a-f]{6}\s[0-9a-f]{9})/i', 1],
    ['wwn',  '/(?<![0-9a-z])(?:wwn-|naa\.)?0x5[0-9a-f]{15}(?:[0-9a-f]{16})?(?![0-9a-z])/i', 0],
    ['wwn',  '/(?<![0-9a-z])naa\.[0-9a-f]{16,32}(?![0-9a-z])/i', 0],
    ['mac',  '/(?<![0-9a-f:-])[0-9a-f]{2}([:-])(?:[0-9a-f]{2}\1){4}[0-9a-f]{2}(?![0-9a-f:-])/i', 0],
    ['uuid', '/(?<![0-9a-f-])[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}(?![0-9a-f-])/i', 0],
    ['label', '/((?:PART)?LABEL=)("[^"\n]*"|\S+)/', 2],
    ['uuid', '/((?:UUID|UUID_SUB)=)("?)(?!<)([0-9A-Fa-f][0-9A-Fa-f-]{3,63})/', 3],
    ['partuuid', '/(?<![0-9a-z-])[0-9a-f]{8}-[0-9a-f]{2}(?![0-9a-z-])/i', 0],
    ['ipv6', '/(?<![0-9a-z:.])(?:[0-9a-f]{1,4}:){7}[0-9a-f]{1,4}(?:\/\d{1,3})?(?![0-9a-z:])/i', 0],
    ['ipv6', '/(?<![0-9a-z:.])(?=[0-9a-f:]*[0-9a-f])(?:[0-9a-f]{1,4}(?::[0-9a-f]{1,4}){0,6})?::(?:[0-9a-f]{1,4}(?::[0-9a-f]{1,4}){0,6})?(?:%[A-Za-z0-9]+)?(?:\/\d{1,3})?(?![0-9a-z:])/i', 0],
    ['ip',   '/(?<![0-9.])(?:(?:25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)\.){3}(?:25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)(?:\/\d{1,2})?(?![0-9]|\.\d)/', 0],
  ];
  foreach ($P as [$cat, $re, $g]) {
    $t = preg_replace_callback($re, function ($m) use ($cat, $g, $ph) {
      if ($g === 0) {
        if ($cat === 'ip' && preg_match('/^(0\.0\.0\.0|127\.0\.0\.1|255\.255\.255\.\d+)(\/\d+)?$/', $m[0])) return $m[0];   // not identifying
        return $ph($cat, $m[0]);
      }
      $v = trim($m[$g], '"');
      if ($v === '' || $v[0] === '<') return $m[0];
      $pre = substr($m[0], 0, strlen($m[0]) - strlen($m[$g]));
      $q = $m[$g][0] === '"' ? '"' : '';
      return $pre . $q . $ph($cat, $v) . $q;
    }, $t);
  }
  return [$t, $n];
}
