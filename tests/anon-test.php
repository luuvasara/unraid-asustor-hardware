<?php
/* The report's anonymiser (include/ac-anon.php) against the example AS6706T of tests/mkserver.sh (kit/render/hwfx host
 * asustor-as6706t: four SATA drives, two NVMe). Every drive serial must be known from what the server has even without
 * Unraid's state files: NVMe in sysfs device/serial; SATA (no such attribute) in VPD page 0x80 and udev's database.
 * The truth is the host's lsblk.json. Run: php tests/anon-test.php <server dir> */
$K = $argv[1];
require __DIR__ . '/../src/usr/local/emhttp/plugins/asustor-hardware/include/ac-anon.php';
require __DIR__ . '/../kit/render/hwfx/lib/hwfx.php';
$fail = 0;
$is = function (string $what, $got, $want) use (&$fail) {
  if ($got === $want) echo "ok   $what\n"; else { echo "FAIL $what: got " . json_encode($got) . ', want ' . json_encode($want) . "\n"; $fail = 1; }
};
$sn = []; foreach (hwfx_json(__DIR__ . '/../kit/render/hwfx/hosts/asustor-as6706t', 'lsblk')['blockdevices'] as $b) if (($b['serial'] ?? '') !== '' && $b['tran'] !== 'usb') $sn[$b['kname']] = $b['serial'];
$known = function () use ($K) { return acs_anon_known(['disks_ini' => "$K/none", 'devs_ini' => "$K/none", 'block' => "$K/sys/block", 'udevdata' => "$K/run/udev/data",
  'usbdev' => "$K/none", 'dmi' => "$K/none", 'hostname' => "$K/none", 'passwd' => "$K/none", 'bylabel' => "$K/none"]); };
$k = $known();
$is('without disks.ini/devs.ini every drive serial is known (' . count($sn) . ' drives)', array_values(array_diff($sn, $k['serial'])), []);
$line = implode(' ', $sn);
$is('a report line with every serial keeps none', array_values(array_filter($sn, function ($s) use ($line, $k) { return strpos(acs_anonymise($line, $k)[0], $s) !== false; })), []);
$sata = array_keys(array_filter($sn, function ($s, $kn) { return strpos($kn, 'sd') === 0; }, ARRAY_FILTER_USE_BOTH));
foreach ($sata as $kn) @unlink(realpath("$K/sys/block/$kn/device") . '/vpd_pg80');
$is('without vpd_pg80: the SATA serials from udev ID_SERIAL_SHORT', array_values(array_diff(array_intersect_key($sn, array_flip($sata)), $known()['serial'])), []);

/* Unraid's disk ids as the only source (no sysfs, no udev database), in every form they are written. Example values. The
 * serial follows the model; some ids have the drive's WWN after it ("_3" and 16 hex digits); USB ids end in "-0:0". Where
 * the serial can be told, it must be gone everywhere (also alone, as in a column of lsblk); an id that does not split that
 * way must be gone as a whole. */
$ids = [   // what => [id, serial, WWN digits or '', the serial is also planted alone]
  'SATA' => ['WDC_WD40EFRX-68N32N0_WD-WCC7K0EXAMP1', 'WD-WCC7K0EXAMP1', '', true],
  'SATA with WWN' => ['ST8000VN004-2M2101_ZPV0EXAMP2_35000c500e0a1b2c3', 'ZPV0EXAMP2', '5000c500e0a1b2c3', true],
  'SAS with WWN in capitals' => ['HUH721212AL5200_8DEXAMP3_35000CCA2A1B2C3D4', '8DEXAMP3', '5000CCA2A1B2C3D4', true],
  'NVMe' => ['Samsung_SSD_980_PRO_1TB_S5GXNX0EXAMP4', 'S5GXNX0EXAMP4', '', true],
  'USB bridge' => ['JMicron_Tech_DD564198EXAMP6-0:0', 'DD564198EXAMP6', '', true],
  'USB bridge with WWN' => ['ASMT_2115_EXAMP7SERIAL_35000c500e0a1b2c7-0:0', 'EXAMP7SERIAL', '5000c500e0a1b2c7', true],
  'unexpected: a number after the serial' => ['KINGSTON_SNV2S1000G_50026B7EXAMP5_1', '50026B7EXAMP5', '', false],
  'unexpected: the serial alone' => ['EXAMP8SERIALONLY', 'EXAMP8SERIALONLY', '', false],
  'unexpected: a serial of four characters' => ['Example_Model_XA9Z', 'XA9Z', '', false],
  'unexpected: nothing after the last underscore' => ['Example_EXAMP10SERIAL_', 'EXAMP10SERIAL', '', false],
  'unexpected: WWN and no serial' => ['EXAMPLE11MODEL_35000c500e0a1b2cb', 'EXAMPLE11MODEL', '5000c500e0a1b2cb', false],
];
@mkdir("$K/x1"); $ini = ['', '']; $i = 0;
foreach ($ids as $what => $d) { $ini[$i % 2] .= '["disk' . $i . "\"]\nid=\"{$d[0]}\"\n"; $i++; }
file_put_contents("$K/x1/disks.ini", $ini[0]); file_put_contents("$K/x1/devs.ini", $ini[1]);
$k = acs_anon_known(['disks_ini' => "$K/x1/disks.ini", 'devs_ini' => "$K/x1/devs.ini", 'block' => "$K/none", 'udevdata' => "$K/none",
  'usbdev' => "$K/none", 'dmi' => "$K/none", 'hostname' => "$K/none", 'passwd' => "$K/none", 'bylabel' => "$K/none"]);
foreach ($ids as $what => $d) {
  $text = "id=\"{$d[0]}\"\n/dev/disk/by-id/ata-{$d[0]} -> ../../sdx\n" . ($d[3] ? "sdx 8:0 {$d[1]} disk\n" : '') . ($d[2] !== '' ? "scsi-3{$d[2]}\n" : '');
  $out = acs_anonymise($text, $k)[0];
  $left = array_values(array_filter([$d[1], $d[2]], function ($v) use ($out) { return $v !== '' && stripos($out, $v) !== false; }));
  $is("disk id, $what: neither the serial nor the WWN is left", $left, []);
}
$out = acs_anonymise('id="' . $ids['SATA with WWN'][0] . '"', $k)[0];
$is('disk id with WWN: the model stays readable, serial and WWN are placeholders', (bool)preg_match('/^id="ST8000VN004-2M2101_<serial-\d+>_<wwn-\d+>"$/', $out), true);
exit($fail);
