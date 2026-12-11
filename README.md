# ASUS TUF FA506NCR resets with AMD data-fabric sync flood (0x08000800)

An ASUS TUF Gaming A15 FA506NCR (Ryzen 7 7435HS, GeForce RTX 3050 Mobile, BIOS 306) resets instead of completing boot, warm reboot, or shutdown. The AMD reset reason is `0x08000800`: "an uncorrected error caused a data fabric sync flood event." The retained kernel logs contain 95 flood markers among 107 recorded resets, across 104 boot segments.

Disabling PCIe ASPM fixed the S5 halt and poweroff path. Boot and warm reboot still flood. Kernel logs show correctable AER errors from the NVIDIA GPU (`01:00.0`) through root port (`00:01.1`), including 22 seconds after a successful boot while the GPU sits idle. The laptop has no integrated GPU. The Ryzen 7 7435HS has no Radeon graphics, so the RTX 3050 is the only display controller.

NTFS is clean, so the Windows Automatic Repair loop is not caused by a dirty filesystem. The evidence points to a hardware fault in the GPU PCIe link or root port, not a Linux configuration problem.

This repository is the public case record: the scripts that ran, the evidence summary, the fix procedure, and the checks that separate a real fix from a cold-boot coincidence. Raw logs stay private.

## The short version in one picture

[![Four steps from a weak PCIe link to a platform reset](docs/diagrams/00-simple-story.png)](docs/DIAGRAMS.md)

The link is weak, the hardware retries what it can, one error escapes correction, and the AMD data fabric resets the laptop. **A driver update, Windows reinstall, or filesystem repair cannot fix this.** The full explanation is in [docs/WHY.md](docs/WHY.md), and all nine diagrams are in [docs/DIAGRAMS.md](docs/DIAGRAMS.md).

## Status

| Path | State as of 2026-12-11 |
|---|---|
| S5 halt and poweroff | Fixed by the ASPM policy change. Two transitions returned the clean `0x00300800` ACPI marker. |
| Boot and warm reboot | Still floods `0x08000800`. The GPU link logs `BadTLP` and `RxErr` before the flood and during normal use. |
| Windows | Falls into Automatic Repair. NTFS volume is clean. Safe Mode not yet tested. |
| GPU link | Prime suspect. Correctable AER errors at idle, no iGPU fallback. |
| Hardware service | Likely required if the EC reset and Safe Mode do not stabilize both systems. |

Read [docs/HOW-TO-FIX.md](docs/HOW-TO-FIX.md) for the full ordered procedure and [docs/HOW-TO-CHECK.md](docs/HOW-TO-CHECK.md) for the evidence commands.

## Driver used

The final configuration uses one NVIDIA driver: the official Ubuntu package `535.309.01-0ubuntu0.24.04.1`. All 16 packages are installed and held. No other NVIDIA driver is installed or active.

| Check | Final state |
|---|---|
| Installed driver | `535.309.01-0ubuntu0.24.04.1` |
| Package count | 16 installed, all held |
| NVIDIA 580 packages | 0 installed |
| DKMS | `nvidia/535.309.01, 7.0.0-43-generic, x86_64: installed` |
| `nvidia-smi` | Reports `535.309.01` |
| PPA or `-open` variant | Not used |
| GSP firmware | Not used (`EnableGpuFirmware=0`) |
| Runfile installer | Not used |

The 580 driver was installed earlier in the investigation, before the final 535 transaction. It also flooded. The final configuration does not contain it. The verified `580.178.04` archive is stored only as a rollback and is not active.

Do not switch to 580, 595, the `-open` variant, a PPA, or a runfile to chase this flood. The flood continued with every driver tested. The driver version is not the root cause.

## What is in this repository

| Path | Purpose |
|---|---|
| `scripts/collect-diagnostics.sh` | Read-only collector for reset reasons, AER errors, ASPM state, link state, NVIDIA status, UEFI entries, and the NTFS dirty flag. |
| `scripts/apply-syncflood-fix.sh` | Applies the reversible GRUB, rtw89, and NetworkManager change. Supports `--dry-run` and auto-restores on failure. |
| `scripts/check-syncflood-fix.sh` | Verifies the new cmdline, `[performance]` ASPM policy, real `LnkCtl` state, rtw89 parameters, AER errors, reset reason, and `nvidia-smi`. |
| `scripts/case-specific/verify-nvidia-535.sh` | The package, DKMS, GLX, Vulkan, UEFI, and journal verifier used for NVIDIA 535.309.01. |
| `scripts/case-specific/install-nvidia-535.sh` | The exact NVIDIA 535.309.01 transaction from this case. It expects the staged packages and the 580.178.04 rollback archive. |
| `docs/HOW-TO-CHECK.md` | Every diagnostic command, what it means, and how to read the result. |
| `docs/HOW-TO-FIX.md` | The full fix sequence, including the Windows and hardware-service paths. |
| `docs/POST-REBOOT-CHECK.md` | The halt-first and poweroff test sequence. |
| `docs/TIMELINE.md` | Chronological record of the repair. |
| `docs/EVIDENCE.md` | Reset counts, AER excerpts, ASPM tables, NTFS and UEFI state. |
| `docs/WHY.md` | The failure mechanism: what `0x08000800`, `BadTLP`, and `RxErr` mean, and what happens at each boot stage. |
| `docs/DIAGRAMS.md` | Nine explanatory images covering the story, the fault location, the stages, the evidence, the checks, the remaining tests, the timeline, and the shutdown test. |
| `docs/diagrams/*.png` | The explanatory diagrams, rendered from the documented evidence. |
| `docs/PROOF.md` | The six proof images, the exact command behind each one, and what it does and does not show. |
| `docs/proof/*.png` | Terminal cards rendered from the real command output, with identifiers redacted. |
| `docs/ASUS-SERVICE.md` | A ready-to-send service request with the evidence summary. |

## Read this before running anything

The scripts change boot parameters, modprobe configuration, and package state. They worked on this machine, with this firmware, and this exact package set. Review them before you run them. Keep a backup of your files and your working boot entry.

Do not run the installer on a healthy machine. Do not run `autoremove`, format a partition, or reinstall an OS to chase this flood. Do not delete Windows. The Windows installation is needed for warranty service and recovery.

## Quick start for an owner with the same symptom

```bash
git clone https://github.com/Atomic78p/FA506NCR-sync-flood.git
cd FA506NCR-sync-flood

# 1. Collect evidence. Read-only. Use sudo for dmesg and NTFS state.
sudo ./scripts/collect-diagnostics.sh

# 2. Preview the fix. Changes nothing.
sudo ./scripts/apply-syncflood-fix.sh --dry-run

# 3. Apply the fix.
sudo ./scripts/apply-syncflood-fix.sh

# 4. Reboot once. The old shutdown path still runs on this reboot.

# 5. Verify the new boot.
sudo ./scripts/check-syncflood-fix.sh

# 6. Run the halt test, then the poweroff test, from docs/POST-REBOOT-CHECK.md.
```

If step 5 reports `RESULT: CONFIG OK (shutdown verdict pending)`, the configuration is active. The reset reason for the reboot into that boot is the pre-fix baseline. The next shutdown is the verdict.

## Environment

| Item | Value |
|---|---|
| Model | ASUS TUF Gaming A15 FA506NCR |
| CPU | AMD Ryzen 7 7435HS, 8 cores, no integrated GPU |
| GPU | NVIDIA GeForce RTX 3050 Mobile (GA107M, `10de:25a2`) |
| GPU root port | `0000:00:01.1` |
| BIOS | FA506NCR.306 (2026-03-19), latest ASUS release at the time |
| SSD | Micron NVMe, firmware V8MA000 |
| OS | Ubuntu 24.04.5 LTS |
| Kernel | 7.0.0-43-generic |
| NVIDIA driver | `535.309.01-0ubuntu0.24.04.1`, official Ubuntu package, 16 packages held |
| Other NVIDIA drivers | None installed. The `580.178.04` rollback archive is stored but not installed. |
| Windows | Windows Boot Manager `Boot0002`, NTFS volume clean |
| Boot order | Ubuntu `Boot0001`, Windows `Boot0002` |

## Symptoms

- The machine resets during boot, warm reboot, and shutdown. It sometimes needs two to five attempts before the desktop appears.
- Windows starts Automatic Repair after a failed boot. The NTFS volume has no dirty flag (`Volume Flags: 0x0000`).
- Failed Ubuntu attempts often leave no kernel log because the reset happens early.
- The problem does not correlate with load or temperature. It happens at idle.
- The machine can run for hours once it boots. One session stayed up for 12 minutes and then flooded on reboot.

## What happens during a reset

1. The PCIe link between the RTX 3050 and its root port produces a correctable `BadTLP` or `RxErr`.
2. The link retries the packet. The kernel logs the error and the machine keeps running.
3. During boot, reboot, or a GPU power transition, the link produces an error that retry cannot fix.
4. The data fabric receives an uncorrected error from the PCIe root complex.
5. The fabric issues a sync flood and resets the platform.
6. The reset reason register records `0x08000800`. No kernel panic, no log flush, no filesystem unmount.

That is why a failed boot leaves no log, why Windows lands in Automatic Repair, and why the machine can look like it lost power. The full mechanism is in [docs/WHY.md](docs/WHY.md).

## Evidence

### Reset reasons

Collected from `/var/log/kern.log*` with `zgrep`:

| Reset reason | Count | Meaning |
|---|---:|---|
| `0x08000800` | 95 | uncorrected error, data fabric sync flood |
| `0x00080800` | 6 | software wrote `0x6` to reset control `0xCF9` (clean) |
| `0x00300800` | 6 lines, 3 events | `0xE` to `0xCF9` plus ACPI power state transition (clean) |

The floods started before any NVIDIA driver change. They continued with NVIDIA 580 and with NVIDIA 535. They occurred with `pcie_aspm=off`, with the default policy, and with `pcie_aspm.policy=performance`.

### GPU AER errors before a flood

A warm reboot at 16:06:46 produced a flood. The journal for that boot contains 9 `BadTLP` lines and 1 `RxErr` in the two seconds between the reboot request and shutdown:

```
16:06:43 reboot requested
16:06:44 nvidia 0000:01:00.0: [ 6] BadTLP
16:06:44 nvidia 0000:01:00.0: [ 0] RxErr (First)
16:06:44 nvidia 0000:01:00.0: PCIe Bus Error: severity=Correctable, type=Data Link Layer
16:06:44 pcieport 0000:00:01.1: AER: Correctable error message received from 0000:01:00.0
16:06:46 systemd-shutdown starts, then the machine resets
```

### GPU AER errors at idle

The next boot reached the desktop and logged the same errors 22 seconds later, with no GPU workload:

```
16:20:43 pcieport 0000:00:01.1: AER: Correctable error message received from 0000:01:00.0
16:20:43 nvidia 0000:01:00.0: PCIe Bus Error: severity=Correctable, type=Data Link Layer
16:20:43 nvidia 0000:01:00.0: [ 6] BadTLP
```

`nvidia-smi` reported P8, 4.37 W, 44 C. The link negotiated 2.5 GT/s x8 at idle and supports 16 GT/s x8 through the root port.

Across the retained logs, 22,300 AER messages name the GPU `01:00.0` and 33 name the root port `00:01.1`. No other device reports AER. All of them are correctable. The dominant types are 20,626 `BadTLP` and 1,677 `RxErr`, with 35 `Timeout` and 2 `Rollover`; 0 uncorrectable or fatal lines were retained. The fatal error is not in the log because the sync flood resets the machine before the kernel can write it to disk.

The AER source list contains only the GPU and its root port. That locates the fault to that link.

### ASPM and native AER

`pcie_aspm=off` does not disable ASPM in hardware. The kernel prints "PCIe ASPM is disabled", but `/sys/module/pcie_aspm/parameters/policy` still shows `[default]`, and `_OSC` reports "not requesting OS control". The firmware keeps its L1/L1SS programming.

Replacing it with `pcie_aspm.policy=performance pcie_ports=native` made the kernel program the links:

- `pcie_aspm` policy: `default [performance] powersave powersupersave`
- `LnkCtl: ASPM Disabled` on GPU `01:00.0`, GPU root port `00:01.1`, Wi-Fi `03:00.0`, Wi-Fi root port `00:02.2`, NVMe `04:00.0`, and NVMe root port `00:02.4`
- `_OSC: OS now controls [PCIeHotplug SHPCHotplug PME AER PCIeCapability LTR DPC]`

The S5 halt at 15:57 then completed with a clean marker:

```
15:59:44 x86/amd: Previous system reset reason [0x00300800]: software wrote 0xE to reset control register 0xCF9
15:59:44 x86/amd: Previous system reset reason [0x00300800]: ACPI power state transition occurred
```

A verifier run on the next boot reported `PASS=18 FAIL=0 WARN=2`, `RESULT: PASS (the transition out of the fixed boot was clean)`.

The warm reboot at 16:06 still flooded. The 16:20 transition also flooded. ASPM tuning fixed the S5 path but not boot or reboot.

`pcie_ecrc=on` is an unknown parameter on kernel 7.0.0-43. The kernel passes it to user space and does not enable ECRC. AER comes from `pcie_ports=native`.

### Other devices

- rtw89 `disable_aspm_l1=Y`, `disable_aspm_l1ss=Y`, `disable_clkreq=Y`, `disable_ps_mode=Y`; NetworkManager Wi-Fi powersave disabled. The reboot flood persisted, so Wi-Fi is not the trigger.
- `d3cold_allowed=1` on the GPU, Wi-Fi, NVMe, and their root ports. This was left unchanged to keep attribution clean.
- No AER errors from NVMe, Wi-Fi, or Ethernet in the flooded transitions.

### Windows

- `/dev/nvme0n1p3` is NTFS, volume state 91, volume flags `0x0000`. The filesystem is clean.
- `bootmgfw.efi` and the BCD exist on the EFI partition.
- Windows Boot Manager is present as `Boot0002`, and Ubuntu remains `Boot0001`.
- Windows reaches Automatic Repair after a failed boot. This is consistent with the GPU link failing during Windows boot.

## Proof images

Every image below is rendered from command output captured on this machine. They are not mockups or AI-generated illustrations. Hostnames, disk identifiers, partition GUIDs, and MAC addresses are redacted. The exact command and interpretation for each image are in [docs/PROOF.md](docs/PROOF.md). The explanatory diagrams at the top of this page are a separate set and are labeled as diagrams, not captured output.

| Reset reasons | AER at idle |
|---|---|
| ![Reset reason markers](docs/proof/01-reset-reasons.png) | ![NVIDIA GPU AER errors while idle](docs/proof/02-aer-idle.png) |
| **95 sync floods among 107 recorded resets** across 104 boot segments. | **`BadTLP` on the GPU link 22 seconds after boot**, at P8 and 4.4 W. |

| ASPM state | NVIDIA 535 only |
|---|---|
| ![ASPM disabled on all six links](docs/proof/03-aspm-links.png) | ![NVIDIA 535 package inventory](docs/proof/04-driver-535.png) |
| **ASPM disabled on the GPU, Wi-Fi, NVMe, and their root ports.** | **16 installed and held 535 packages, zero 580 packages.** |

| UEFI and NTFS | Clean halt verifier |
|---|---|
| ![UEFI boot order and NTFS state](docs/proof/05-uefi-ntfs.png) | ![Clean halt verifier result](docs/proof/06-verifier-pass.png) |
| **Ubuntu `Boot0001`, Windows `Boot0002`, NTFS flags `0x0000`.** | **Clean halt: `PASS=18 FAIL=0 WARN=2`.** |

A rendered terminal card shows what the machine printed. It is not a photograph of the screen. If a support agent requires an unedited screenshot, run the same command and photograph the screen. The Windows Automatic Repair screen needs a phone photo because it cannot be captured from Ubuntu.

## What was tried

| Change | Result |
|---|---|
| Official NVIDIA 535.309.01, 16 packages held; 580 removed | Driver works; GLX and Vulkan normal; floods continue |
| Kernel 43 retained, kernel 44 removed | Kernel 43 is the working kernel; floods continue |
| `pcie_aspm.policy=performance pcie_ports=native` | S5 halt and poweroff clean; boot and reboot still flood |
| rtw89 ASPM, CLKREQ, PS workarounds; Wi-Fi powersave off | No effect on the flood |
| Remove `quiet splash nomodeset` | Verbose boot; GPU and desktop still work |
| `systemctl halt` | Clean `0x00300800` |
| `systemctl reboot` | Flood `0x08000800`, GPU AER immediately before |
| BIOS 306 | Already the latest ASUS release |
| SSD firmware V8MA000 | Already current |

Remaining tests: EC reset, Windows Safe Mode, a one-off NVIDIA blacklist boot, keeping the GPU link out of D3cold, and ASUS service.

## Hypothesis

The RTX 3050 PCIe link is marginal. It produces correctable data-link and physical-layer errors during normal operation and during power transitions. The AMD data fabric turns one of those errors into a sync flood and resets the machine. NVMe, Wi-Fi, and Ethernet report no AER errors.

[docs/WHY.md](docs/WHY.md) explains the evidence for this chain, what each error type means, and the tests that would falsify it.

Possible causes:

- GPU BGA or solder damage, or mainboard trace damage.
- Root port `00:01.1` defect.
- Firmware link-training bug in BIOS 306 or the EC.
- A power-delivery fault on the GPU rail during link-state changes.

The laptop has no iGPU, so the failing link is also the only display path. A software workaround can reduce the blast radius but cannot repair the link.

## Request

- ASUS: is this a known FA506NCR or BIOS 306 issue? Is there a BIOS or EC update, a link-speed setting, or a service procedure? Does this pattern qualify for warranty repair?
- FA506NCR owners: does your unit show `BadTLP` or `RxErr` on `01:00.0`, or `0x08000800` sync floods? Have you found a workaround?
- PCI and NVIDIA maintainers: is `BadTLP` plus `RxErr` at idle on a dGPU-only laptop enough to call the link marginal, or should I collect more data first?

## What this repository does not claim

The ASPM change did not repair the flood on boot or warm reboot. It fixed the S5 path and made the GPU link errors visible. A clean result after a cold boot is weaker evidence than a clean result after a controlled halt, because a cold power cycle can clear the reset marker.

## Privacy

Serial numbers, disk UUIDs, MAC addresses, Wi-Fi identifiers, and the username are not included in this repository. Review any diagnostic report before posting it; the collector can capture UUIDs and PCI addresses.

## License

MIT. See [LICENSE](LICENSE).
