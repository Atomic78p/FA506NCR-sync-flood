# ASUS service request

Use this text in the ASUS support form or email. Replace the placeholders. Do not publish the serial number in the public repository.

---

**Subject:** FA506NCR resets with AMD data-fabric sync flood `0x08000800`; GPU PCIe link logs BadTLP at idle

**Model:** ASUS TUF Gaming A15 FA506NCR

**Serial number:** `<add your serial here>`

**BIOS:** FA506NCR.306 (2026-03-19), the latest release available at the time

**SSD:** Micron NVMe, firmware V8MA000

**Operating systems:** Ubuntu 24.04.5 LTS (kernel 7.0.0-43-generic) and Windows 11, UEFI dual-boot

## Symptom

The machine resets during boot, warm reboot, and shutdown. The next boot reports:

```
x86/amd: Previous system reset reason [0x08000800]: an uncorrected error caused a data fabric sync flood event
```

The retained kernel logs contain 95 flood markers among 107 recorded resets, across 104 boot segments. Windows falls into Automatic Repair. Ubuntu often needs two to five attempts before it reaches the desktop.

## Evidence

The NVIDIA GPU is the only display controller. The Ryzen 7 7435HS in this model has no integrated Radeon graphics. The GPU sits at `0000:01:00.0` behind root port `0000:00:01.1`.

The GPU link logs correctable AER errors at idle, with no GPU workload:

```
nvidia 0000:01:00.0: [ 6] BadTLP
nvidia 0000:01:00.0: PCIe Bus Error: severity=Correctable, type=Data Link Layer
nvidia 0000:01:00.0: [ 0] RxErr (First)
pcieport 0000:00:01.1: AER: Correctable error message received from 0000:01:00.0
```

`nvidia-smi` reports P8, about 4 W, and 44 C at the time of the errors. The link negotiated 2.5 GT/s x8 at idle and supports 16 GT/s x8.

The errors also appear two seconds before a warm-reboot flood.

Those logged errors are correctable, and the link retries them. The error that triggered the sync flood was not corrected, and it is not in the log because the reset reaches the platform before the kernel can write it. The reset reason register is the record that an uncorrected error occurred. Across the retained logs, 22,333 AER messages name this GPU or its root port, and none name another device.

This is why the ticket is about the link, not about a driver or a filesystem.

## What has been tried

- Installation of the official Ubuntu NVIDIA 535.309.01 package set, 16 packages held, zero 580 packages remaining.
- NVIDIA 580.178.04 rollback archive verified and tested. The flood continued.
- Kernel 7.0.0-43-generic retained. Kernel 44 tested and removed. The flood continued on both.
- `pcie_aspm.policy=performance pcie_ports=native` in the kernel cmdline. The S5 halt and poweroff transitions became clean (`0x00300800`), but boot and warm reboot still flood.
- rtw89 ASPM, CLKREQ, and power-save disabled. NetworkManager Wi-Fi powersave disabled. No change to the flood.
- Read-only NTFS check: volume state 91, volume flags `0x0000`. The Windows filesystem is clean, yet Windows still enters Automatic Repair.
- BIOS 306 and SSD firmware V8MA000 confirmed current.
- Windows Automatic Repair loop reproduced after a failed boot.

The case record, scripts, and evidence summary are here:

`https://github.com/Atomic78p/FA506NCR-sync-flood`

Visual proof, rendered from the command output on the machine:

`https://github.com/Atomic78p/FA506NCR-sync-flood/blob/main/docs/PROOF.md`

## Request

1. Is this a known issue on the FA506NCR or BIOS 306?
2. Is there a BIOS or EC update that changes PCIe link training or power management on the GPU root port?
3. Does the `BadTLP` and `RxErr` pattern at idle qualify for warranty inspection of the GPU, mainboard, or root port?
4. What is the service procedure? I want the GPU and mainboard PCIe path inspected, not another operating system reinstall.

The machine has no integrated GPU, so the failing link is also the only display path. A software workaround cannot repair it.

---

## Notes for the ticket

- Attach the `collect-diagnostics.sh` report and the two most recent `check-syncflood-fix.sh` logs.
- Attach the six images from `docs/proof/` if the form accepts images.
- Attach a photo of the Windows Automatic Repair screen.
- Include the exact BIOS version and the SSD firmware version.
- Do not attach your serial number to a public GitHub issue. Put it only in the private ASUS ticket.
- Keep Windows installed. It is part of the recovery and warranty path.
