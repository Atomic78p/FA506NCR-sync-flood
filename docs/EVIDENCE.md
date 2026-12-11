# Evidence

This file holds the raw observations behind the report. Values are copied from the kernel log, `lspci`, `nvidia-smi`, `ntfsinfo`, and `efibootmgr`. Disk UUIDs and serial numbers are omitted.

![The evidence at a glance](diagrams/09-evidence-summary.png)

Six numbers summarize the case. The sections below give each one a source and a log excerpt.

## Reset reasons

From `/var/log/kern.log*`:

| Reset reason | Count | Meaning |
|---|---:|---|
| `0x08000800` | 95 | Uncorrected error caused a data fabric sync flood |
| `0x00080800` | 6 | Software wrote `0x6` to reset control `0xCF9` (clean) |
| `0x00300800` | 6 lines, 3 events | `0xE` to `0xCF9` plus ACPI power state transition (clean) |

Total reset markers: 107. Total kernel boot segments in the same logs: 104, split into 98 on kernel 7.0.0-43-generic and 6 on kernel 7.0.0-44-generic. The two counts come from different log features and do not map one-to-one after rotation. A segment can start mid-boot, a boot can leave no marker, and rotation can split a boot across files. Treat 95 as the number of retained flood markers, not as an exact count of every reset the machine has ever had.

The flood rate is not a rare event. It occurred on roughly nine out of ten power transitions before the ASPM change.

## GPU AER before the 16:06 flood

The warm reboot at 16:06:43 ended in `0x08000800`. In the two seconds before the reset, the journal recorded 9 `BadTLP` lines and 1 `RxErr`:

```
16:06:44 nvidia 0000:01:00.0: [ 6] BadTLP
16:06:44 nvidia 0000:01:00.0: PCIe Bus Error: severity=Correctable, type=Data Link Layer
16:06:44 nvidia 0000:01:00.0: [ 0] RxErr (First)
16:06:44 pcieport 0000:00:01.1: AER: Correctable error message received from 0000:01:00.0
```

Those errors are correctable, and the link layer retried them. The flood was triggered by a later error that the link could not correct. The reset reason register reports an uncorrected error; that fatal line is not in the log because the reset happens first.

The kernel log file did not retain this burst, because the reset interrupted the shutdown. The lines come from `journalctl -b -2 -k` for boot `898a9aa4`.

## GPU AER at idle on the 16:20 boot

The next boot reached the desktop. Twenty-two seconds later, with no GPU workload:

```
16:20:43 pcieport 0000:00:01.1: AER: Correctable error message received from 0000:01:00.0
16:20:43 nvidia 0000:01:00.0: PCIe Bus Error: severity=Correctable, type=Data Link Layer
16:20:43 nvidia 0000:01:00.0: [ 6] BadTLP
```

`nvidia-smi` at the same time:

```
NVIDIA GeForce RTX 3050 Laptop GPU, 535.309.01, P8, 4.37 W, 44 C
```

The GPU was idle and cool. The link was still dropping transactions.

## AER inventory across the retained logs

| Signal | Lines | Layer |
|---|---:|---|
| `BadTLP` | 20,626 | data link |
| `RxErr` | 1,677 | physical |
| `Timeout` | 35 | data link |
| `Rollover` | 2 | data link |
| `severity=Uncorrectable` | 0 | none retained |
| `severity=Fatal` | 0 | none retained |

| Source address | Lines |
|---|---:|
| `0000:01:00.0` (RTX 3050) | 22,300 |
| `0000:00:01.1` (GPU root port itself) | 33 |
| NVMe, Wi-Fi, Ethernet, other | 0 |

64 of the 104 retained boot segments logged at least one AER message. One boot logged 18,254 lines, another 2,694, and the current boot logged a handful. That variance is consistent with a marginal link that sometimes trains clean.

Counts are log lines, not unique events. One error can produce several lines, and a reset can discard the tail of a segment. Treat the totals as a lower bound.

## Link state

| Device | Address | Role | Current link | Max link | ASPM before | ASPM after |
|---|---|---|---|---|---|---|
| NVIDIA RTX 3050 | `01:00.0` | GPU | 2.5 GT/s x8 idle | 16 GT/s x8 | Disabled | Disabled |
| Root port | `00:01.1` | GPU bridge | 2.5 GT/s x8 idle | 16 GT/s x8 | Disabled | Disabled |
| RTL8852BE | `03:00.0` | Wi-Fi | 2.5 GT/s x1 | 5 GT/s x1 | L1 enabled | Disabled |
| Root port | `00:02.2` | Wi-Fi bridge | 2.5 GT/s x1 | 5 GT/s x1 | L1 enabled | Disabled |
| Micron NVMe | `04:00.0` | SSD | 8 GT/s x4 | 16 GT/s x4 | L1 enabled | Disabled |
| Root port | `00:02.4` | NVMe bridge | 8 GT/s x4 | 16 GT/s x4 | L1 enabled | Disabled |

The GPU link was already at `ASPM Disabled` before the fix. That is why an ASPM-only explanation does not fit the GPU errors. The Wi-Fi and NVMe links did change, and the S5 path improved after the change.

The GPU negotiated a lower speed at idle, which is normal for a power-managed dGPU. The errors happened at that lower speed, so link training at the maximum rate is not required to trigger them.

## `_OSC` and ASPM policy

Before adding `pcie_ports=native`, the kernel reported that it was not requesting control:

```
ACPI: _OSC: not requesting OS control; OS requires [ExtendedConfig ASPM ClockPM MSI]
```

After the fix, the kernel requested and received native control:

```
ACPI: _OSC: OS now controls [PCIeHotplug SHPCHotplug PME AER PCIeCapability LTR DPC]
```

That change is what made the `LnkCtl` programming and the AER messages visible.

ASPM policy after the fix:

```
default [performance] powersave powersupersave
```

`pcie_ecrc=on` produced:

```
Unknown kernel command line parameters "pcie_ecrc=on", will be passed to user space.
```

ECRC was not enabled by that parameter. AER worked through `pcie_ports=native`.

## Clean halt transition

The halt at 15:57:24 produced this marker on the next boot:

```
2026-12-11T15:59:44 x86/amd: Previous system reset reason [0x00300800]: software wrote 0xE to reset control register 0xCF9
2026-12-11T15:59:44 x86/amd: Previous system reset reason [0x00300800]: ACPI power state transition occurred
```

Verifier result on that boot:

```
PASS=18 FAIL=0 WARN=2
RESULT: PASS (the transition out of the fixed boot was clean)
```

This is the strongest positive result in the case. It proves the ASPM and rtw89 changes reached the S5 path.

## Windows and NTFS

`ntfsinfo -m` on the Windows partition:

```
Volume State: 91
Volume Flags: 0x0000
```

Volume state 91 is normal. Flags `0x0000` means the volume is clean. Windows still entered Automatic Repair, so the trigger is not a dirty filesystem.

The EFI partition contains:

```
EFI/Microsoft/Boot/bootmgfw.efi
EFI/Microsoft/Boot/BCD
```

UEFI entries:

```
Boot0001* Ubuntu
Boot0002* Windows Boot Manager
BootOrder: 0001,0002,0003,0004
```

The Windows boot files were present throughout. The repeated resets are the likely cause of any later boot-file damage, not the other way around.

## Hardware inventory

| Item | Value |
|---|---|
| CPU | AMD Ryzen 7 7435HS, 8 cores, 16 threads |
| Integrated GPU | None enumerated |
| Discrete GPU | NVIDIA GeForce RTX 3050 Mobile, `10de:25a2`, GA107M |
| GPU root port | `0000:00:01.1` |
| Wi-Fi | Realtek RTL8852BE, `10ec:b852`, `03:00.0` |
| NVMe | Micron `MTFDKBA512QGN-1BN1AABGA`, firmware V8MA000 |
| BIOS | FA506NCR.306, 2026-03-19 |
| Microcode | `0xa40410a` |
| Kernel | 7.0.0-43-generic |
| NVIDIA | 535.309.01, `EnableGpuFirmware=0`, `DynamicPowerManagement=0x00`, `nvidia-drm modeset=0` |

The only display controller is the NVIDIA GPU. `lspci` shows no AMD VGA or display device. DRM shows `simpledrm` as card0 and NVIDIA as card1. There is no iGPU-only boot path.

## Driver inventory at the end

| Item | Value |
|---|---|
| Installed driver | `535.309.01-0ubuntu0.24.04.1`, official Ubuntu package |
| Installed packages | 16, all held |
| NVIDIA 580 packages | 0 installed |
| DKMS | `nvidia/535.309.01, 7.0.0-43-generic, x86_64: installed` |
| `nvidia-smi` | `535.309.01` |
| PPA, `-open`, GSP, runfile | Not used |

Check it with:

```bash
dpkg-query -W -f='${db:Status-Status} ${Package} ${Version}\n' 'libnvidia-*-535' 'nvidia-*-535' 'nvidia-firmware-535-*' 'xserver-xorg-video-nvidia-535' 2>/dev/null |
  awk '$1 == "installed" { print $2, $3 }' | sort
dpkg-query -W -f='${db:Status-Status} ${Package}\n' 'nvidia-*-580' 2>/dev/null | grep '^installed ' || echo 'no 580 packages installed'
apt-mark showhold | grep -E 'nvidia|linux-image|linux-headers'
dkms status | grep -i nvidia
nvidia-smi --query-gpu=driver_version --format=csv,noheader
```

The 580.178.04 set was installed earlier, then removed. It remains only as a verified rollback archive. It is not the final driver.

## Ruled out

| Hypothesis | Evidence |
|---|---|
| NVIDIA 580 driver is the root cause | The flood continued with 535.309.01. |
| Kernel 44 is the root cause | The flood continued on kernel 43. |
| rtw89 Wi-Fi is the root cause | Disabling rtw89 ASPM, CLKREQ, and PS did not stop the reboot flood. |
| Dirty NTFS causes Automatic Repair | Volume flags `0x0000`; the volume is clean. |
| `pcie_aspm=off` disables ASPM | Policy stayed `[default]`; `LnkCtl` showed L1 enabled on several links. |
| ASPM alone explains the boot flood | The GPU link was already ASPM-disabled before the fix and still logged AER errors. |
| The GPU is overheating | Errors occurred at 44 C and 4.37 W, at idle. |
| The flood is caused by load | It happened at idle and during boot, with no workload. |
| A cold boot proves a fix | A cold power cycle can clear the reset marker. Only a controlled halt or poweroff is strong evidence. |

## Still open

- Whether the EC reset changes the boot behavior.
- Whether Windows Safe Mode boots with the NVIDIA driver disabled.
- Whether `d3cold_allowed=0` on the GPU and root port changes the warm-reboot result.
- Whether the link errors persist with the NVIDIA driver fully unloaded.
- Whether ASUS treats this as a warranty mainboard or GPU repair.

## Measurement notes

- `journalctl -k` was empty on this system. Kernel messages were read with `sudo dmesg` and `/var/log/kern.log`.
- The RTC was wrong. Journal times can jump after NTP correction. Use the boot ID and `/proc/uptime` when the clock is suspect.
- AER is rate-limited. A single visible `BadTLP` can represent hundreds of suppressed events. Check `aer_ratelimit` lines.
- The reset marker describes the transition into the current boot, not the current boot's health.
