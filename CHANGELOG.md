# Changelog

Copied by the build from the <CHANGES> block of asustor-hardware.plg; edit the .plg, not this file.

## 2026.12.18b
- Asustor Control is now Asustor Hardware, from its own repository: https://github.com/luuvasara/unraid-asustor-hardware. What the plugin does is unchanged; the page is under Utilities, Asustor Hardware.
- Installing it on a server with Asustor Control moves that plugin's settings over once (LCD, LEDs and buttons, button scripts, bay order, Main page labels, the cached LED/button add-on), stops its services and removes it with Unraid's plugin remove (by hand if that fails), so only one set of daemons runs. The History chart and the Action Log go on where they were.
- The behaviour log is now written to /mnt/user/appdata/asustor-hardware/hwlog. The log of Asustor Control in /mnt/user/appdata/asustor-control stays where it is and is no longer pruned; delete it when you no longer need it.
- Notifications and reports name Asustor Hardware; a hardware report goes to the issues of the new repository.
- Main page: the bay label's tooltip says what it is and where it comes from, ex. "Bay 2 of Asustor AS6706T" and "Shown by the Asustor Hardware plugin", plus a line while the bay order is not confirmed; it shows at every pointer position, also in Firefox. A screen reader is given the same text in place of the label.
- Shared plugin kit updated (f4ff77f): two drives that Unraid lists under one id, and an NVMe drive that reports its id twice, each keep an identity of their own; a SMART report without health data shows as unknown, not healthy.
- The daemons restart with the install; reload the plugin's page.

## 2026.12.18a
- Sleep blink: a bay's green LED blinks slowly, 2 s on and 2 s off, while Unraid reports its disk spun down, so a sleeping disk can be told from an idle one at the front. On the first I/O it is steady again at the next check (within a second with the default settings) and blinks off per I/O as before. On by default; switch it off under LEDs and Buttons, Sleep blink. Other rhythms: sleep_blink_on_ms and sleep_blink_off_ms in leds.cfg, ex. 2800 and 200.
- Needs the kernel's LED timer trigger, which the LED/button add-on loads; without it, and for disks Unraid does not list (unassigned devices), the light stays steady as before.
- The bay table on LEDs and Buttons says which bays are in the slow blink.
- The daemons restart with the update; reload the plugin's page.

## 2026.12.13b
- LED/button add-on: a build for kernel 6.18.64-Unraid, the kernel of Unraid 7.3.6 and 7.4.1. Until now the add-on had a build for 6.18.58 only, so on these releases it refused, and the front-panel LEDs and buttons kept their firmware state.
- The daemons restart with the update; reload the plugin's page.

## 2026.12.13a
- Report: a drive's serial is also replaced when Unraid's disk id ends in the drive's WWN (fixed in 2026.12.12a, published with this release). A report made with an earlier version can show such a serial: read it before posting.
- Hardware log: PWM events name what FanCtrl Plus 2 reacted to (CPU, a disk group, the auxiliary sensor or idle). Before, it read only FanCtrl Plus 1's file and every event said "?°C unknown source".
- This release also carries the changes of 2026.12.11a and 2026.12.12a below, which were not published on their own.
- The daemons restart with the update; reload the plugin's page.

## 2026.12.12a
- Buttons: a press is acted on when it happens. Before, presses could wait unseen until about fourteen more had followed, and then all their actions ran at once.
- Start, stop and restart only signal the plugin's own daemons. A pid file left behind whose number now belongs to another process is no longer taken for a running daemon, on the pages too, and every daemon removes its pid file when it ends.
- An LCD that is switched off in the settings is no longer logged as a failed start.
- Start, stop and restart say in the Action Log what did not start or stop, ex. "Services started, except: asustor-lcd".
- LED/button add-on: a failed install or load is reported instead of passing as loaded; start loads the add-on also when only one of its two drivers is missing; Remove leaves the drivers loaded when another package provides them.
- Hardware log: a write that ends short on a full pool is taken back before it is sent again, so the day file gets no cut row and no repeated rows. Something that is not a regular file under the day file's name can no longer hold the monitor.
- Hardware monitor: the fan chip is found again when its hwmon number changes (ex. after a driver reload); before, fan values stayed empty until a restart.
- History: a stopped fan shows as 0 RPM; a missing reading stays a gap.
- LED daemon: a drive that comes back in another bay under the same device name is followed; a Locate Stop sent right after a Locate is no longer lost; no "bad array subscript" lines in /var/log/asustor-leds.log for empty bays; it does not start when its timer cannot be set up, instead of running without a pause.
- LED daemon: Stop and Restart could miss the daemon now and then and then took ten seconds longer; it now ends at once every time.
- Buttons: long_press_s written by hand as 08 is read as 8 s (before, it broke the long press); text, 0 or a value over 30 falls back to 3 s.
- LCD tab: Apply with no screen ticked says "Choose at least one screen." instead of bringing the default screens back.
- Overview: the LCD preview shows the 16 characters the panel shows.
- Hardware tab: AHCI capabilities that cannot be read are shown as not known instead of "offered" and "supported".
- Report: a drive's serial is also replaced when Unraid's disk id ends in the drive's WWN, and an id that cannot be split is replaced whole. A report made with an earlier version can show such a serial: read it before posting.
- Report: a report too long for a link goes into the issue form's new "Report file" field.
- The daemons restart with the update; reload the plugin's page.

## 2026.12.11a
- The pages say when a request fails, next to the control that sent it, ex. "Locate failed: HTTP 500 Internal Server Error." (also no answer from the server, a reply that is not readable, or an error reply). Before, a failure was silent: the page kept its old values and the driver install said "Installing..." for ever.
- Report: when the collector fails or hits its 90 s time limit, the report now says so ("### collector incomplete: ...") instead of looking complete; before, its exit status was never read.
- The package carries its description: installing it now shows what the plugin is for under "PACKAGE DESCRIPTION:" instead of an empty heading.
- Shared plugin kit updated (139ebb6): the drive map behind the bay map and Main page labels finds each drive by an id that does not change (WWN, NVMe id, else model and serial) and knows more of its names. Nothing to set.
- After updating, reload the plugin's page; nothing needs restarting.

## 2026.12.05a
- Report: the anonymiser also takes SATA and SAS drive serials from the kernel (VPD page 0x80) and from udev, not only from Unraid's disk list and the NVMe serial attribute, so a drive serial is replaced also for a drive that Unraid does not list.
- After updating, nothing needs restarting.

## 2026.11.09d
- The behaviour log fix of 09c now also accepts the link in the form Unraid actually writes it (../cache/appdata, relative), not only /mnt/cache/appdata. Same checks as in 09c.

## 2026.11.09c
- The behaviour log is written again when appdata is an exclusive share. Unraid then shows /mnt/user/appdata as a link to the pool (for example /mnt/cache/appdata), and the symlink protection refused it, so the rows stayed in RAM and the Overview said "cannot write ... (code 3)". That link is now followed only when it points to appdata on a pool and Unraid's share settings say appdata is exclusive on that same pool; everything below it is still opened without following links. The rows still in RAM are written at the next flush.
- A missing log folder is now created the same way, so it can never be created through a link.

## 2026.11.09b
- New icon: the AS6706T front, its LCD and six trays. The Plugins page now shows the icon, a description and a support link (the GitHub issues), and the Utilities tile uses the same icon.
- The Community Applications description and the README now describe the current tabs. No change in what the plugin does.

## 2026.11.09a
- New Overview tab: the AS6706T drawn as it looks, front and rear, after Asustor's installation guide, with each bay's drive, temperature and state, live. The hardware monitor, drive temperatures, LCD preview, action log and actions are on the same tab, as before.
- Bay labels on the Main page: each drive in a bay shows "Bay 1" to "Bay 6" after its name. They can be switched off on the Overview.
- The bay order (bay N = the controller's port N) is marked "not confirmed" until you check it with Locate and set Bay order confirmed on the LEDs and Buttons tab. A corrected bay order there now moves the drawing and the Main page labels too.
- New History tab: CPU and hottest-drive temperature, fan PWM and speed over 1, 6 or 12 hours, with Unraid's warning and critical lines and a table of the same numbers. It replaces the fan chart of the old status tab.
- New Hardware tab: board, BIOS and CPU, which Asustor drivers are loaded, the SATA controller's link and error counters, each drive's port, firmware and SMART counters, known issues checked on this server, and firmware.
- New Report tab: an anonymised hardware report to copy, download or send as an issue.
- Tabs now read Overview, LCD, LEDs and Buttons, History, Hardware, Report, About, like the QNAP and Synology plugins.
- On a server that is not an AS6706T, the drawing and the bay labels are left out and the page says why; everything else works as before.

## 2026.11.06a
- New About tab: the installed version, the latest changes and links. Updates print the latest changes in a box at the end of the install output.
- The page is now four tabs of Unraid's own tab bar: Asustor Control (status), LCD Settings, LEDs and Buttons, About. What each tab shows is unchanged.
- Screenshots in the README show one panel each.

## 2026.10.27d
- Front-panel LEDs: per-bay disk activity (blinks on I/O) and fault LEDs (Unraid marks the disk disabled/invalid or with read errors), status LED follows the array (steady = started, slow blink = parity check/rebuild, fast blink = stopped; red = a disk is disabled, invalid or missing). Bays map to the ASM1166 SATA ports; override on the new LEDs & Buttons tab.
- Locate: blink one bay's (or every bay's) red LED for 30 s from the LEDs & Buttons tab
- USB Copy button: configurable short/long press action (log, notification, locate, own script); default log only, no built-in shutdown
- Optional LED/button driver add-on: Unraid's kernel lacks leds-gpio and gpio-keys-polled, so the add-on installs them (plus LED triggers) for exactly the running kernel and refuses on a kernel it has no build for. First build: 6.18.58-Unraid (Unraid 7.3.4). Temporary until the Asustor Platform Drivers plugin (Terebi42) merges the same modules (https://github.com/Terebi42/unraid-asustor-pfd/pull/1); when that package provides leds-gpio and gpio_keys_polled for the running kernel, the add-on uses them and installs nothing of its own. Package: root:root, dirs 755, files 644.
- Driver watchdog: when the Asustor kernel drivers are missing (e.g. after an Unraid update with no matching Asustor Platform Driver build) the page shows a red banner, Unraid raises one notification per boot, and the hardware monitor records it in the Action Log and stays up instead of exiting

## 2026.10.27c
- Behaviour log retention no longer uses find on the log dir path: it runs in the same perl helper as the writes, in the hwlog dir pinned through O_NOFOLLOW|O_DIRECTORY fds, and removes only regular files (lstat) named hwlog-YYYY-MM-DD.csv / pwm-events-YYYY-MM-DD.log older than 30 days. A log dir swapped to a symlink is refused, so nothing outside it can be deleted. Tests: retention keeps symlinks, other names and today's file; a decoy dir behind a swapped-in symlink stays untouched.

## 2026.10.27b
- Behaviour log hardening, race-free: the day and events files are opened with O_NOFOLLOW (perl sysopen), each directory from appdata down with O_NOFOLLOW|O_DIRECTORY and the next one through the previous directory's fd, so a symlink planted or swapped in at any moment, including between a check and the write, is never followed. An existing log dir is no longer chown/chmod-ed (mode 755 only when the daemon creates it). On a refusal the rows stay buffered and the Action Log gets one warning. Tests cover planted and raced-in symlinks on the day file, the events file, the hwlog dir and its parent.

## 2026.10.27a
- Behaviour log: symlink checks on the log dir and day files (superseded by 2026.10.27b); process names from /proc are reduced to [A-Za-z0-9._-] before they are logged. (Never released on its own.)
- README: screenshots of both tabs (example data, rendered in the new offline harness tests/harness/), known limits (front LEDs and buttons, missing driver build after an Unraid update), credits up front.

## 2026.10.26a
- Published: install and update from GitHub (https://github.com/luuvasara/unraid-asustor-control). The .plg now has a pluginURL, so Unraid's update check sees new versions; the package is downloaded from the repository's packages/ folder and checked against its MD5 before it is installed. No change in what the plugin does.

## 2026.09.23a
- Behaviour log gains a whole-system cpu_busy_pct column (from /proc/stat), and PWM-change lines carry it too
- PWM-change lines show the TCP peer of a named process (e.g. smbd and the SMB client address), since the 15-char process name truncates Samba's client tag
- No more "sort: write error" noise in the daemon log after each event

## 2026.09.21i
- PWM-change lines always name the top CPU consumer from 1% (second entry from 5%), so small bursts that still move the fan are visible

## 2026.09.21h
- (supersedes 21g, never installed) a child reaped inside the window no longer inflates its parent CPU figure; such lines are marked "+reaped child, not counted"

## 2026.09.21g
- PWM-change attribution looks back over the last 60 s (FanCtrl Plus polls once a minute, so the heat source is up to a minute before the change), and charges exited helper processes to their parent so short bursts are not lost

## 2026.09.21f
- Fix hwmon daemon failing to start after an upgrade: the previous instance's background sleep held the lock fd for up to 10 s and the new instance gave up immediately. The sleep child no longer inherits the lock, the daemon waits up to 15 s for it, and the rc script now reports (Action Log + install output) if a daemon dies right after start instead of silently succeeding.

## 2026.09.21e
- (supersedes 21d, never installed) process scan tolerates PIDs exiting mid-scan, docker ps bounded by a 3 s timeout, event buffer capped

## 2026.09.21d
- Every PWM change is written to the Action Log with what FanCtrl Plus reacted to (CPU or disk, the temperature, the hottest drive) and the processes that used the most CPU time and I/O in the 10 s before the change, with their Docker container. Same events go to appdata hwlog/pwm-events-YYYY-MM-DD.log (30-day retention).

## 2026.09.21c
- Behaviour logger: asustor-hwmon now samples every 10 s (PWM, RPM, CPU package/core temps, CPU clock, throttle counter, FanCtrl Plus' chosen temp+source, per-NVMe and per-disk temps), buffers in RAM and appends to /mnt/user/appdata/asustor-control/hwlog/hwlog-YYYY-MM-DD.csv every 5 min, 30-day retention. Chart CSV unchanged (30 s).
- Status tab shows the log's file count, size, last write and any write error
- Fix duplicate hwmon daemons after a restart: the old instance's deferred TERM handler deleted the new instance's pid file. Daemons now handle TERM immediately, only remove their own pid file, and the rc stop sweeps strays.
- tools/hwlog-report.py: offline analysis of the behaviour log (run on a workstation)

## 2026.09.21b
- Tabs use Unraid's native tab component, so the black/gray/azure themes style them (active tab was white with light text on dark themes)
- Chart axis labels, gridlines and RPM series take their colours from the active theme

## 2026.09.21a
- LCD fan screen reads the hwmon chip directly (was stuck on "No data" since fan control moved to FanCtrl Plus)
- Remove script now also removes asustor-hwmon, its logs and pid files
- Pre-install cleans stale asustor-control.plg copy and obsolete fanctl.ini from the flash data dir
- build.sh: static files 644, executables 755 (were group-writable)

## 2026.05.29c
- Add persistent hardware monitor daemon (sysfs poller, CSV history survives page reload)

## 2026.05.29b
- Strip fan control — use FanCtrl Plus instead. Plugin now provides LCD/LED control and hardware monitoring only.

## 2026.05.29a
- Fix boot failure: preserve current txz on flash during pre-install cleanup

## 2026.05.28a
- Remove bundled kernel modules — use Terebi42/unraid-asustor-pfd plugin instead
- Kernel modules auto-update on Unraid upgrades via ich777 builds
- Plugin now ships userspace only: fanctl, LCD, LED, WebGUI

## 2026.05.17c
- Clean up old .txz versions from flash on upgrade (prevent accumulation)
- Fix boot: load hwmon-vid dependency + run depmod before asustor_it87
- Rebuild kernel modules for 6.12.87-Unraid (was 6.12.85, broke after kernel update)

## 2026.05.12f
- Fix timezone: strip \r from ident.cfg, handle Kiev→Kyiv zoneinfo rename
- LCD preview: left-align to match real LCD
- Fix LCD fan screen RPM parsing (stray } from JSON)

## 2026.05.12c
- Defaults: low_temp=55, high_temp=65, cpu_weight=0 (match proven fanspeed script)
- Log TEMP WARNING when any drive exceeds Unraid warn threshold

## 2026.05.12b
- Exclude NVMe temps from HDD fan curve (separate thresholds)
- Extract stop_daemon() in rc.d, move mkdir to daemon startup
- LCD screen_fan: single awk instead of 3 sed calls
- Fix drawFanCurve JS defaults to use Unraid thresholds
- Deduplicate getFanConfig dynamix.cfg parsing

## 2026.05.12a
- Fix chart hover padding mismatch on dual Y-axis
- Trim action.log from daemon writes (cap 200 lines)
- Unify config defaults across daemon/PHP/JS (cpu_weight=0.2)
- Support nct* hwmon chips alongside it8*

## 2026.05.12
- Dual Y-axis chart: left axis °C (temps), right axis PWM (0-255)
- PWM/mode changes logged to Action Log
- Chart scale labels with units

## 2026.05.11g
- Fix fan oscillation: disable conflicting fanspeed userscript, re-assert PWM every 5s

## 2026.05.11f
- Fix fan oscillation: re-assert PWM every 10s to prevent SmartGuardian override
- Chart legend tooltips, action log from rc.d events
- Improved stop reliability (wait for process exit)

## 2026.05.11e
- WebGUI: fan speed history chart, live LCD preview, action log
- Add hysteresis and ramp_step to WebGUI fan config
- Tune default fan curve: wider range (35-60), lower cpu_weight (0.3)

## 2026.05.11d
- Green status LED: solid ON via IT8625E GP47 Simple I/O + GPIO control
- Add led_on/led_off commands to rc.d service script

## 2026.05.11c
- Rewrite fanctl and LCD daemons in pure bash (no Python/pyserial dependency)
- Fix txz directory permissions (755 safety check in build.sh)

## 2026.05.11b
- Bundle all 3 kernel modules (add asustor.ko for LED/button support)
- Add build-from-source script (build-modules.sh)
- Fix module load order: gpio -> hwmon -> platform

## 2026.05.11a
- Initial release
- Fan control daemon: linear curve, SMART temps, parity/spindown modes
- LCD daemon: Asustor serial protocol, 6 info screens, configurable rotation
- WebGUI settings page with live status, fan curve visualization
- Includes asustor_it87 and asustor_gpio_it87 kernel modules
