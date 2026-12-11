# Post-boot checks: kernel 43, NVIDIA 535, PCIe sync-flood fix

This is the verification sequence for the ASPM and rtw89 change. Run it after `apply-syncflood-fix.sh` and one reboot.

The current working state in this case: kernel `7.0.0-43-generic`, NVIDIA `535.309.01`, 16 NVIDIA 535 packages installed and held, zero 580 packages, kernel 44 removed. UEFI `BootOrder` starts `0001,0002` (Ubuntu, then Windows Boot Manager).

The old cmdline contained `pcie_aspm=off`. On this firmware that parameter only told Linux not to touch firmware ASPM. It did not disable ASPM. The fix removes it, sets the kernel policy to `performance`, enables native PCIe control and ECRC, and applies the RTL8852BE power workarounds.

![Test shut down before restart](diagrams/13-shutdown-test.png)

Run the halt gate first. A clean marker allows the poweroff test. A flood at either gate stops the sequence and points to hardware.

## 1. Apply the fix

From the repository root:

```bash
./scripts/apply-syncflood-fix.sh --dry-run     # optional preview, changes nothing
sudo ./scripts/apply-syncflood-fix.sh
```

Expected last line:

```
OK: sync-flood fix staged; grub.cfg checked; <kernel> initramfs regenerated.
```

The script backs up `/etc/default/grub`, `/boot/grub/grub.cfg`, and the two new config files under `$HOME/FA506NCR-diagnostics/backups-<stamp>/`. It runs `update-grub` and `grub-script-check`, verifies the generated linux line, and restores everything automatically if any step fails. It does not touch kernel packages, NVIDIA packages, UEFI variables, Windows, or the GRUB layout.

## 2. Reboot once

Unplug the USB mouse and other non-essential peripherals first. Save all work. Then:

```bash
sudo systemctl reboot
```

This reboot still shuts down the old configuration, so it can flood or bootloop. If it bootloops, hold the power button until the machine is fully off, wait ten seconds, and power on. The new parameters apply to the next boot.

## 3. First check after the fix boot

```bash
sudo ./scripts/check-syncflood-fix.sh
```

The script writes a timestamped log under `$HOME/FA506NCR-diagnostics`. It checks:

- the new parameters are in `/proc/cmdline` and `pcie_aspm=off` is gone;
- `/sys/module/pcie_aspm/parameters/policy` shows `[performance]`;
- the real `LnkCtl` ASPM state for the GPU, GPU root port, Wi-Fi, Wi-Fi root port, NVMe, and NVMe root port;
- the four rtw89 workarounds are `Y`;
- `_OSC` native control, ECRC messages, AER errors, reset reason, and a quick `nvidia-smi` check.

Expected result on the first run: `RESULT: CONFIG OK (shutdown verdict pending)`. The AMD reset reason shown there belongs to the reboot into this boot and was still the old configuration. A `0x08000800` line is the baseline, not a failure. The next shutdown is the test.

If the first check reports `FAIL`, do not run the halt or poweroff tests. Keep the log and fix the failed item first.

## 4. Halt control test

Save work. Then:

```bash
sudo systemctl halt
```

Wait for the machine to stop. If it halts but does not power off, hold the power button until it is off, wait ten seconds, and power on. Run the check again:

```bash
sudo ./scripts/check-syncflood-fix.sh
```

This run is in verdict mode. Expected: `RESULT: PASS (the transition out of the fixed boot was clean)` and no `0x08000800` marker.

## 5. Poweroff (ACPI S5) test

Only after the halt test is clean:

```bash
sudo systemctl poweroff
```

Power on and run the check once more. Expected: `RESULT: PASS`.

If halt is clean but poweroff floods, the remaining fault is in the BIOS ACPI S5 path. If both flood, the ASPM change did not hold.

## 6. NVIDIA gate

After the transition tests, run the case-specific verifier:

```bash
sudo ./scripts/case-specific/verify-nvidia-535.sh post-reboot |
  tee "$HOME/FA506NCR-diagnostics/nvidia-535-post-syncflood-$(date +%Y%m%d-%H%M%S).log"
```

Require `RESULT: PASS`, 16 holds, zero 580 packages, GLX and Vulkan on NVIDIA `535.309.01`, and UEFI order `0001,0002`. The known diagnostic-induced Xid 32 is the only accepted exception on `no_nvidia_xid`.

## Reading the reset reason

`journalctl -k` is empty on this system. Kernel messages go to `dmesg` and `/var/log/kern.log`. The AMD line is:

```
x86/amd: Previous system reset reason [0x...]: ...
```

- `0x08000800`: uncorrected error caused a data fabric sync flood. This is the failure.
- `0x00080800`: software wrote `0x6` to reset control register `0xCF9`. Clean.
- `0x00300800`: ACPI power state transition or `0xE` to `0xCF9`. Clean.
- no line: cold power-on or a clean S5. Not a flood, but weaker evidence.

A cold power cycle can clear the marker. One clean result after a cold boot is weaker evidence than a clean halt or poweroff transition from the fixed boot.

## If the machine does not boot or bootloops

1. Hold the power button until fully off, wait ten seconds, and power on.
2. At the ASUS screen, hold `Esc` to show the GRUB menu.
3. Edit the Ubuntu entry and remove `pcie_aspm.policy=performance pcie_ports=native pcie_ecrc=on` from the `linux` line.
4. Boot, then restore the pre-fix configuration:

```bash
latest=$(ls -1dt "$HOME/FA506NCR-diagnostics"/backups-*/ | head -n 1)
sudo cp "${latest}grub.default.bak" /etc/default/grub

if [[ -f "${latest}70-rtw89-power.conf.bak" ]]; then
  sudo cp "${latest}70-rtw89-power.conf.bak" /etc/modprobe.d/70-rtw89-power.conf
else
  sudo rm -f /etc/modprobe.d/70-rtw89-power.conf
fi

if [[ -f "${latest}zz-disable-wifi-powersave.conf.bak" ]]; then
  sudo cp "${latest}zz-disable-wifi-powersave.conf.bak" /etc/NetworkManager/conf.d/zz-disable-wifi-powersave.conf
else
  sudo rm -f /etc/NetworkManager/conf.d/zz-disable-wifi-powersave.conf
fi

sudo update-grub
sudo update-initramfs -u -k "$(uname -r)"
sudo reboot
```

If the two config files existed before the fix, restore their `.bak` copies from the same backup directory instead of deleting them.

Do not run `autoremove`, do not reinstall kernel 44, do not re-add `pcie_aspm=off`, and do not change the UEFI boot order.
