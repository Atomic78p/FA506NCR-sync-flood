# How to check the FA506NCR sync-flood case

This guide collects the evidence that separates a sync flood from a normal reset, a driver crash, and a dirty Windows filesystem. Run the commands as root where noted. Every command here is read-only.

The meaning of each result, and the failure mechanism behind it, is in [WHY.md](WHY.md). Read it when a value needs interpretation.

The one-shot collector does most of this work:

```bash
sudo ./scripts/collect-diagnostics.sh
```

It writes a timestamped report under `$HOME/FA506NCR-diagnostics`. Review the report before sharing it. It can contain disk UUIDs and EFI partition GUIDs.

![Five steps to check the case](diagrams/10-check-flow.png)

The steps below explain each stage. The image is the short version: collect, read the marker, find the errors, compare the devices, and judge the transition.

## 1. Before you collect anything

- Back up your files. A machine that resets during boot can corrupt an open filesystem.
- Do not keep rebooting to "see if it happens again." Every flood is another chance to damage the Windows boot files.
- Change one variable at a time. If you change GRUB, the driver, and the BIOS in one pass, you cannot attribute the result.
- Use Shut Down, not GUI Restart, while the warm-reboot path is suspect.

## 2. Read the reset reason

The AMD reset reason is the ground truth. The kernel prints it on the next boot:

```bash
sudo dmesg | grep -a 'Previous system reset reason'
```

Across retained logs:

```bash
zgrep -a -h 'Previous system reset reason' /var/log/kern.log* |
  sed -E 's/.*\[(0x[0-9a-fA-F]+)\]: (.*)/\1 | \2/' |
  sort | uniq -c | sort -rn
```

| Code | Meaning | Verdict |
|---|---|---|
| `0x08000800` | Uncorrected error caused a data fabric sync flood | Failure |
| `0x00080800` | Software wrote `0x6` to reset control register `0xCF9` | Clean software reset |
| `0x00300800` | ACPI power state transition, or `0xE` to `0xCF9` | Clean power transition |
| no line | Cold power-on or a clean S5 | Not a flood, but weaker evidence |

`journalctl -k` is empty on this laptop. Use `dmesg` for the current boot and `/var/log/kern.log` for history. If `dmesg` is restricted, run it with `sudo`.

The marker describes the transition **into** the current boot. A flood line on the first boot after a fix is the pre-fix shutdown, not a verdict on the new configuration.

## 3. Check for PCIe AER errors

```bash
sudo dmesg | grep -aiE 'AER|PCIe Bus Error|BadTLP|BadDLLP|RxErr|Corrected error|Uncorrected error'
```

Look for the device address in each line. In this case every error points at `0000:01:00.0`, the RTX 3050, through root port `0000:00:01.1`.

A correctable error is still important. A correctable `BadTLP` or `RxErr` means the link is retraining or dropping a transaction. The AMD data fabric can turn one uncorrectable event into a sync flood.

Check for rate limiting too:

```bash
sudo dmesg | grep -ai 'aer_ratelimit'
```

A line such as `aer_ratelimit: 630 callbacks suppressed` means the log is hiding hundreds of errors.

## 4. Check ASPM and the real link state

The kernel parameter and the hardware state are different things.

```bash
cat /sys/module/pcie_aspm/parameters/policy
```

Expected after the fix: `default [performance] powersave powersupersave`.

`pcie_aspm=off` on this firmware leaves the policy at `[default]`. It tells Linux not to manage ASPM. It does not clear the firmware's L1/L1SS programming.

Now read `LnkCtl`, which is the hardware truth:

```bash
sudo lspci -vv -s 01:00.0 | grep -E 'LnkCap:|LnkCtl:'
sudo lspci -vv -s 00:01.1 | grep -E 'LnkCap:|LnkCtl:'
sudo lspci -vv -s 03:00.0 | grep -E 'LnkCap:|LnkCtl:'
sudo lspci -vv -s 00:02.2 | grep -E 'LnkCap:|LnkCtl:'
sudo lspci -vv -s 04:00.0 | grep -E 'LnkCap:|LnkCtl:'
sudo lspci -vv -s 00:02.4 | grep -E 'LnkCap:|LnkCtl:'
```

After the fix, all six showed `ASPM Disabled`. Before the fix, the Wi-Fi, Wi-Fi root port, NVMe, NVMe root port, and Ethernet links showed `ASPM L1 Enabled`.

Read the current speed and width:

```bash
for d in 0000:01:00.0 0000:00:01.1; do
  echo "$d speed=$(cat /sys/bus/pci/devices/$d/current_link_speed) width=$(cat /sys/bus/pci/devices/$d/current_link_width)"
done
```

An idle GPU may downclock to 2.5 GT/s. That is normal. A link that errors at 2.5 GT/s x8 while idle is not normal.

Check D3cold:

```bash
for d in 0000:01:00.0 0000:00:01.1 0000:03:00.0 0000:00:02.2 0000:04:00.0 0000:00:02.4; do
  echo "$d d3cold_allowed=$(cat /sys/bus/pci/devices/$d/d3cold_allowed)"
done
```

This case left `d3cold_allowed=1` on all six to keep attribution clean. A later test can set it to `0` on the GPU and its root port.

## 5. Check native PCIe control and ECRC

```bash
sudo dmesg | grep -a '_OSC'
sudo dmesg | grep -ai 'ecrc'
```

After the fix, `_OSC` reports `OS now controls [PCIeHotplug SHPCHotplug PME AER PCIeCapability LTR DPC]`. Before the fix it reported `not requesting OS control`.

`pcie_ecrc=on` is unknown to kernel 7.0.0-43. The kernel logs `Unknown kernel command line parameters "pcie_ecrc=on"` and does not enable ECRC. AER still works through `pcie_ports=native`. You can drop `pcie_ecrc=on` if you want a cleaner cmdline, but it is harmless.

## 6. Check the NVIDIA driver

```bash
nvidia-smi --query-gpu=name,driver_version,pstate,power.draw,temperature.gpu --format=csv
dkms status | grep -i nvidia
modinfo -F version nvidia
lsmod | grep -E '^nvidia'
```

For this case the expected state was:

- 16 packages at `535.309.01-0ubuntu0.24.04.1`, all held.
- Zero installed 580 packages.
- DKMS entry `nvidia/535.309.01, 7.0.0-43-generic, x86_64: installed`.
- `nvidia-smi` reports `535.309.01`.

No other NVIDIA driver should be installed. If `dpkg-query -W -f='${Package} ${Version}\n' 'nvidia-*-580' 'nvidia-*-595' 2>/dev/null` shows installed 580 or 595 packages, the machine is not in the tested configuration.

The flood continued with every driver tested. The driver version is not the root cause.

## 7. Check the Windows filesystem without mounting it

Use the read-only NTFS state command. Do not mount the Windows partition read-write from Linux while Windows is in Automatic Repair.

```bash
sudo apt install ntfs-3g   # provides ntfsinfo
sudo blkid /dev/nvme0n1p3
sudo ntfsinfo -m /dev/nvme0n1p3
```

Look at:

- `Volume State: 91` is normal.
- `Volume Flags: 0x0000` means the volume is clean.
- A non-zero dirty flag means Windows did not shut down cleanly.

In this case the volume was clean. Automatic Repair was not caused by a dirty filesystem.

## 8. Check the UEFI boot entries

```bash
sudo efibootmgr -v
```

The expected order in this case:

- `Boot0001` Ubuntu
- `Boot0002` Windows Boot Manager
- `BootOrder` starts `0001,0002`

Do not reorder or delete entries while diagnosing. If `Boot0002` is missing, stop and fix that before any Windows repair.

## 9. Check the boot attempts

```bash
journalctl --list-boots --no-pager | tail -n 10
last -x | head -n 20
```

Short boots that end at 1 to 2 seconds are resets during early boot, before the NVIDIA driver loads. A boot that reaches the desktop and then floods is a different failure point.

The RTC on this laptop was wrong, so boot times in the journal can jump after NTP correction. Use the boot ID and `/proc/uptime` when the clock is suspect.

## 10. Read the result

| Observation | Meaning |
|---|---|
| `0x08000800` on a controlled halt or poweroff from the fixed boot | The fix did not hold. Stop the test sequence and keep the log. |
| `0x08000800` only on the first boot after applying the fix | Baseline from the old shutdown path. Judge the next transition. |
| `0x00300800` after a halt or poweroff | Clean transition. Repeat once to confirm. |
| `BadTLP` or `RxErr` at idle | The link itself is failing. Software cannot repair it. |
| AER errors only after a driver load | The driver unbind or shutdown path is involved. Test with the driver blacklisted. |
| NTFS dirty flag set | Run `chkdsk` from Windows recovery before anything else. |
| No iGPU in `lspci` | The dGPU is the only display path. Plan for service rather than a permanent iGPU fallback. |

## 11. Save this before asking for help

Collect and keep:

1. The full `collect-diagnostics.sh` report.
2. The last two `check-syncflood-fix.sh` logs.
3. The output of `sudo lspci -vv -s 01:00.0` and `-s 00:01.1`.
4. The reset-reason counts.
5. A photo of the Windows Automatic Repair screen and the exact menu path you used.
6. The BIOS version and the SSD firmware version.

Redact serial numbers, UUIDs, MAC addresses, and Wi-Fi identifiers before posting publicly.
