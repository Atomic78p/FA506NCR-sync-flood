# Why the machine resets

The operating system is not crashing. The reset comes from the AMD data fabric, below the OS. The errors on the path to that reset come from the NVIDIA GPU link.

This document explains what the reset code means, what the PCIe errors mean, what happens during a failed boot or reboot, and which explanations the evidence rules out. The same explanation in pictures is in [DIAGRAMS.md](DIAGRAMS.md).

![Four steps from a weak PCIe link to a platform reset](diagrams/00-simple-story.png)

The short version: the link is marginal, the hardware retries what it can, one error escapes correction, and the AMD data fabric resets the laptop. The sections below explain each step.

## The short answer

The PCIe link between the RTX 3050 at `0000:01:00.0` and its root port at `0000:00:01.1` is running at the edge of its electrical margin. It produces correctable data-link and physical-layer errors during normal operation. The hardware retries those packets, so the machine keeps running and the kernel logs the errors.

During a boot, reboot, or GPU power transition, the error burst grows. When the fabric receives an error it cannot correct, it triggers a data fabric sync flood and resets the platform. The reset reason register records `0x08000800`. The kernel cannot log the fatal error, because the reset happens first.

```
        NVIDIA RTX 3050                  AMD SoC
      +----------------+   PCIe x8   +------------------+
      | 0000:01:00.0   |<----------->| 0000:00:01.1     |
      | GPU and link   |  2.5 GT/s   | GPU root port    |
      +--------+-------+    idle     +---------+--------+
               |                                |
               | BadTLP, RxErr                  | AER report
               | correctable, retried           |
               v                                v
        signal integrity                data fabric
                                                |
                                uncorrectable error detected
                                                |
                                                v
                                sync flood, platform reset
                                       0x08000800
```

## What the reset code means

On every boot the kernel reads the AMD reset reason register and prints the previous reset. The line on this machine is:

```
x86/amd: Previous system reset reason [0x08000800]:
an uncorrected error caused a data fabric sync flood event
```

The kernel decodes the code for you. The important parts:

- **Uncorrected error.** Some component reported an error that the error-correction machinery could not fix.
- **Data fabric.** AMD's on-chip interconnect. It moves data between the CPU cores, memory, and I/O, including the PCIe root complexes.
- **Sync flood.** A containment response. The fabric broadcasts sync traffic and resets the platform instead of continuing with data it cannot trust. Thermal shutdown and kernel panic are different events.

The reset happens below the OS. Nothing in Linux or Windows gets a chance to handle it, flush logs, or unmount filesystems. That is why the machine looks like it lost power.

The other reset codes in the retained logs are clean paths:

| Code | Meaning | Count |
|---|---|---:|
| `0x08000800` | uncorrected error, data fabric sync flood | 95 |
| `0x00080800` | software wrote `0x6` to reset control `0xCF9` | 6 |
| `0x00300800` | software wrote `0xE` to `0xCF9`, ACPI power transition | 3 events |

The `0xCF9` resets are the normal reboot and poweroff path. The clean halt at 15:57 produced these markers on the next boot.

## What the PCIe errors mean

PCIe moves data in packets called TLPs. Each packet carries a link CRC (LCRC) and a sequence number. The receiver checks both. If a packet arrives corrupted or out of order, the receiver asks the sender to replay it.

Two error types appear in the logs:

| Error | Layer | What the receiver saw |
|---|---|---|
| `BadTLP` | data link | a TLP failed its LCRC or sequence check |
| `RxErr` | physical | a symbol or encoding error at the receiver |

Both are **correctable**. The link retries the packet and the system continues. A few correctable errors during hot plug or link training are normal. Thousands at idle are not.

The retained logs contain:

| Signal | Lines | Layer | Meaning |
|---|---:|---|---|
| `BadTLP` | 20,626 | data link | corrupted or out-of-order TLP |
| `RxErr` | 1,677 | physical | receiver symbol error |
| `Timeout` | 35 | data link | replay timer expired |
| `Rollover` | 2 | data link | replay counter wrapped |
| `severity=Uncorrectable` | 0 | - | none survived to disk |
| `severity=Fatal` | 0 | - | none survived to disk |

Counts are log lines, not unique events. One error can produce several lines. 64 of the 104 retained boot segments logged at least one AER line. One boot logged 18,254 lines; the current boot logged a handful. That variance is what a marginal link looks like. Sometimes it trains clean, sometimes it degrades.

The absence of an uncorrectable or fatal line does not mean no uncorrectable error occurred. The reset reason register says one did. A sync flood resets the platform in microseconds, before the kernel can write the fatal record to disk. The correctable lines are the near misses. The reset reason register records the event that was not corrected.

## Where the errors come from

The logs name the source of each AER message:

| Source | Lines |
|---|---:|
| `0000:01:00.0` (RTX 3050) | 22,300 |
| `0000:00:01.1` (GPU root port itself) | 33 |
| NVMe, Wi-Fi, Ethernet, other | 0 |

The AER source list contains only the GPU and its root port. The fault domain is that link, not the whole fabric.

![Only the GPU link reports errors; SSD, Wi-Fi, and Ethernet are clean](diagrams/07-fault-chain.png)

The GPU is the only device with a display path, and it is the only device reporting errors. That combination is why the fault follows the GPU link into both operating systems.

The link negotiates 2.5 GT/s x8 at idle and supports 16 GT/s x8. Bandwidth is not the constraint. The errors are consistent with a signal-integrity problem. They appear at P8, around 4.4 W, and 45 C, so heat and workload are not the trigger.

## The fault chain

1. The GPU link runs with little electrical margin.
2. BadTLP and RxErr occur. The link retries the packet, and the kernel logs a correctable error.
3. During link training, a power-state change, or a driver unbind, the error rate spikes.
4. The link reports an error that replay cannot fix.
5. The data fabric receives an uncorrected error from the PCIe root complex.
6. The fabric issues a sync flood and resets the platform.
7. Firmware starts again and retrains the link. If training succeeds long enough, the OS boots. If not, the machine resets again.

That loop explains the two to five boot attempts. It also explains why a machine that has been up for hours can still flood on the next reboot. The failures cluster around transitions.

![Five stages: cold boot, warm reboot, idle, shut down, and Windows boot](diagrams/14-stage-map.png)

Each stage puts the link through a different transition. Shut down is the only one verified clean. The sections below take them one at a time.

## What happens during a failed boot

Firmware trains the PCIe link from scratch. Link training is the most demanding moment for signal integrity: the transmitter and receiver negotiate speed, width, equalization, and clock recovery.

If the link produces an uncorrectable error during training, before the GPU firmware loads, the fabric resets the machine. No kernel log exists for that attempt, because the kernel never started. This is why some failed boots leave no marker.

If training succeeds, the GPU firmware loads and the driver binds. A burst during that window produces the same result. A boot succeeds when the link stays clean through both windows.

## What happens during a warm reboot

A warm reboot requests a platform reset through `0xCF9`. Power rails may stay up, and the GPU may still be powered while the root port and fabric reset. The GPU can drive the link during that window.

The 16:06 reboot is the clearest recorded sequence:

```
16:06:43  reboot requested (efibootmgr --bootnext 0002; systemctl reboot)
16:06:44  9 x BadTLP, 1 x RxErr from 0000:01:00.0
16:06:46  systemd-shutdown starts syncing filesystems
16:06:46  the machine resets
16:08:02  next boot reports 0x08000800
```

The burst happened after the reboot request and before shutdown completed. The GPU was not under load. Windows never booted, and `BootNext` was consumed by the flood.

That is also why `systemctl halt` can be clean while `systemctl reboot` floods. A halt quiesces the link and powers down. A warm reboot resets the fabric while the GPU is still alive on the link.

![A clean shut down compared with a crashing restart](diagrams/08-halt-vs-reboot.png)

## What happens during an idle session

The link does not sit still. It enters and exits low-power states, retrains, and performs equalization in the background. Those transitions can fail on a marginal link.

At 16:20:43, 22 seconds after a clean boot, the GPU logged two BadTLP errors with no GPU workload. `nvidia-smi` reported P8, 4.36 W, and 45 C. The link was idle by every software measure and still produced errors.

## What happens in Windows

Windows loads its own NVIDIA driver and initializes the same GPU over the same link. The same fault can reset Windows in the same window.

After several failed boots, the Windows Boot Manager starts Automatic Repair. That screen is a consequence of the resets, not the cause. The NTFS volume is clean (`Volume Flags: 0x0000`), so the filesystem is not driving the repair loop.

Ubuntu shows the same pattern: two to five attempts before the desktop appears, and no log from the failed attempts.

## Why the software fixes did not stop it

Each change removed one possible cause and left the link fault in place.

| Change | What it ruled out |
|---|---|
| NVIDIA 580.196.07 to 535.309.01 | a driver-version regression. Both flood. |
| Kernel 7.0.0-44 to 7.0.0-43 | a kernel regression. Both flood. |
| `pcie_aspm=off`, then `pcie_aspm.policy=performance` | ASPM as the sole cause. It fixed the halt path, not boot or reboot. |
| rtw89 ASPM, CLKREQ, and powersave changes | Wi-Fi as the trigger. No AER lines from Wi-Fi. |
| NTFS read-only check | filesystem corruption. The volume is clean. |
| BIOS 306, SSD firmware V8MA000 | outdated firmware. Both were current. |
| Idle test at P8 and 4.4 W | heat or workload. The errors happen at idle. |

The ASPM change is the exception. Disabling ASPM removed the L1 entry and exit transitions on the link. The halt path then completed with `0x00300800` instead of `0x08000800`. That is a real improvement, and it also shows that the failure depends on link power-state transitions. Boot and warm reboot still train and reset the link, so they still fail.

A controlled poweroff test remains in [POST-REBOOT-CHECK.md](POST-REBOOT-CHECK.md). The halt transition is verified clean.

## What is still unknown

The logs locate the fault to the GPU link. They cannot say which physical part is marginal:

- GPU package or BGA solder joints.
- Root port `00:01.1` or its BGA.
- PCB traces between the GPU and the SoC.
- Reference clock, power delivery, or filtering on the GPU rail.
- Firmware link training in BIOS 306 or the EC.

The NVIDIA driver's power management may also contribute. The 16:06 burst happened while the driver was being torn down. The link already errors at idle with the driver loaded, so the driver can be part of the trigger but cannot explain the idle errors.

## Tests that would settle it

Run these one at a time. Back up your files first. Do not keep rebooting to test.

| Test | What it isolates | If the machine stabilizes | If it still floods |
|---|---|---|---|
| EC reset | firmware and EC state | firmware or EC involvement | hardware more likely |
| Windows Safe Mode | the NVIDIA driver | driver power management | hardware or firmware |
| Linux with `modprobe.blacklist=nvidia,nvidia_drm,nvidia_modeset,nvidia_uvm` and `nomodeset` | the driver bind | driver involvement | link or firmware fault |
| `d3cold_allowed=0` on `01:00.0` and `00:01.1` | D3cold transitions | power-state path | not D3cold alone |
| Lower link speed in BIOS, if available | signal integrity at a lower rate | marginal link | deeper fault |
| ASUS board-level service | GPU, root port, traces | repair or replacement | further diagnosis |

The blacklist boot is a one-off GRUB edit. It does not change the permanent cmdline. Keep the permanent cmdline without `nomodeset`.

## What ASUS should inspect

Give the service center the repository link and the proof images. Ask for a board-level check, not an OS reinstall.

The specific items:

1. GPU BGA and root port `00:01.1` solder joints.
2. PCIe traces between the GPU and the SoC.
3. Reference clock and power delivery on the GPU rail.
4. EC and BIOS link training on the GPU root port.
5. A known-good mainboard or GPU swap to confirm the fault follows the hardware.

The machine has no integrated GPU. The failing link is also the only display path, so a software workaround cannot restore a second path.

## Glossary

| Term | Meaning |
|---|---|
| AER | Advanced Error Reporting, the PCIe capability that reports link errors to the OS. |
| TLP | Transaction Layer Packet, the unit of PCIe data transfer. |
| LCRC | Link CRC, the checksum on each TLP. |
| Replay | The link layer resends a packet after a correctable error. |
| Correctable | The hardware fixed the error by retrying. The system continues. |
| Uncorrectable | The hardware could not fix the error. The platform may reset. |
| ASPM | Active State Power Management, PCIe link power states L0s and L1. |
| D3cold | The device is fully powered off. |
| Root port | The PCIe bridge in the SoC that connects a device to the fabric. |
| Data fabric | AMD's interconnect between CPU cores, memory, and I/O. |
| Sync flood | A fabric containment response that resets the platform. |
| BGA | Ball grid array, the solder package under the GPU and SoC. |

## Related documents

- [EVIDENCE.md](EVIDENCE.md): the raw counts and log excerpts.
- [DIAGRAMS.md](DIAGRAMS.md): the same mechanism as three explanatory images.
- [HOW-TO-CHECK.md](HOW-TO-CHECK.md): the commands that produced the evidence.
- [HOW-TO-FIX.md](HOW-TO-FIX.md): the ordered repair procedure.
- [PROOF.md](PROOF.md): the proof images and their sources.
- [TIMELINE.md](TIMELINE.md): the chronological record.
