# Timeline

All times are Asia/Bangkok (UTC+07). The RTC on this laptop was wrong for part of the investigation, so some journal timestamps jump after NTP correction. The boot IDs and the reset markers are the reliable anchors.

![Six checkpoints from 2026-12-11](diagrams/12-timeline.png)

The table below has the exact times, boot IDs, and commands.

## Before 2026-12-11

| Time | Event | Result |
|---|---|---|
| Retained logs begin 2026-11-17 | The first retained sync flood appears at 2026-11-17 22:48. | 95 `0x08000800` markers accumulated by 2026-12-11. |
| 2026-12-10, evening | NVIDIA 580.196.07 boot attempt. | Failed boot; the next boot reported `0x08000800`. |
| 2026-12-10, evening | Restore the verified 580.178.04 set. | Rollback verified; boot loop continued. |
| 2026-12-10 22:38:17 | Install the 16 official NVIDIA 535.309.01 packages. | DKMS built for `7.0.0-43-generic`; packages held. |
| 2026-12-10 22:38 to 23:15 | Verify the driver, GLX, Vulkan, UEFI, and package state. | Driver works; floods continue. |
| 2026-12-10 23:16 | Live NVIDIA module load after Xorg was already running. | 443 `BadTLP` lines; `aer_ratelimit: 630 callbacks suppressed` in 5 seconds. Attributed to a dual-owner simpledrm/NVIDIA state, not to the driver install alone. |

## 2026-12-11

| Time | Event | Result |
|---|---|---|
| 02:30 to 02:47 | Purge kernel 44 and 9 related packages. | Kernel 43 is the only installed kernel; no `/boot/*44*` files. |
| 05:20 | Correct the boot-time record. | The apparent 85-minute suspend was an RTC and NTP correction, not a suspend. |
| 05:26 | Harden the NVIDIA verifier. | Full ICD `vulkaninfo` had triggered Xid 32; the verifier now uses the NVIDIA ICD with a timeout. |
| 05:45 | Re-analyze `pcie_aspm=off`. | It only stops Linux from managing ASPM. The firmware keeps L1/L1SS. |
| 05:52:57 | Apply the sync-flood fix. | GRUB, rtw89, and NetworkManager changes staged; backup `backups-20261211-055257`. |
| 05:53:49 | First boot on the new configuration. | `pcie_aspm` policy `[performance]`; all six `LnkCtl` links show `ASPM Disabled`. |
| 15:53:12 | Run the verifier on boot `e976b63e`. | `PASS=17 FAIL=0 WARN=3`, `RESULT: CONFIG OK (shutdown verdict pending)`. |
| 15:57:24 | `sudo systemctl halt`. | Machine powers down. |
| 15:58:04 | Brief boot `84f86c12`. | Too short to inspect; transition out was clean. |
| 15:59:43 | Boot `898a9aa4`. | Reset marker `0x00300800`: ACPI power state transition and `0xE` to `0xCF9`. First clean transition after 93 recorded floods. |
| 16:02:11 | Run the verifier on boot `898a9aa4`. | `PASS=18 FAIL=0 WARN=2`, `RESULT: PASS (the transition out of the fixed boot was clean)`. |
| 16:06:43 | `efibootmgr --bootnext 0002 && systemctl reboot`. | Warm reboot test toward Windows. |
| 16:06:44 | GPU AER before the flood. | `nvidia 0000:01:00.0: [6] BadTLP`, `[0] RxErr`, `pcieport 0000:00:01.1: AER: Correctable error`. |
| 16:08:02 | Boot `d5cfdfe5`. | `0x08000800` again. `BootNext` was cleared; firmware fell back to Ubuntu. Windows did not boot. |
| 16:20:18 | Boot `d5cfdfe5` ends. | Flood after 12 minutes. |
| 16:20:21 | Boot `16ff8c31`. | `0x08000800` again. User reports Windows still goes to Automatic Repair and Ubuntu needed three attempts. |
| 16:20:43 | GPU AER at idle on the new boot. | `BadTLP`, `RxErr`, correctable Data Link Layer error from `01:00.0`. `nvidia-smi` P8, 4.37 W, 44 C. |
| 16:27 | Hardware conclusion recorded. | GPU link errors at idle, no iGPU fallback, NTFS clean. Software cannot repair the link. |
| 16:34 | Publish the case report as a secret gist. | `https://gist.github.com/Atomic78p/72d2c16e6c00ff75059e1bed57a32e3b` |
| 16:49 | Assemble this public repository. | Scripts sanitized; docs added. |

## What the timeline shows

The first fix changed the S5 transition from a flood to a clean ACPI marker. That result is real and repeatable: two clean transitions, one verifier PASS.

The same fix did not change boot or warm reboot. The GPU logged `BadTLP` and `RxErr` before the flood and again at idle. The failure moved from "shutdown always floods" to "boot and warm reboot flood, idle link still errors." That is the signature of a marginal link, not a configuration mistake.

## Next tests, in order

1. EC reset: shut down, unplug the charger, hold power for 40 seconds, plug in, wait 5 seconds, power on.
2. Windows Safe Mode: Automatic Repair, Advanced options, Troubleshoot, Advanced options, Startup Settings, Restart, press 4 or 5.
3. One-off NVIDIA blacklist boot from the GRUB editor.
4. `d3cold_allowed=0` on `01:00.0` and `00:01.1`.
5. ASUS service if the link errors persist.

Do not run these in one pass. Record the reset reason after each one.
