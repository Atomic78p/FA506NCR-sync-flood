# How to fix the FA506NCR sync-flood case

This is the exact sequence used on the ASUS TUF FA506NCR, in the order it was run. It includes what worked, what did not, and where the software path ends and hardware service begins.

Read [WHY.md](WHY.md) first if you want the mechanism behind the steps: what `0x08000800`, `BadTLP`, and `RxErr` mean, and why disabling ASPM fixes the halt path but not boot or reboot.

![The remaining tests, in order](diagrams/11-fix-path.png)

Phases 0 to 6 cover the backup, baseline, driver, ASPM, and halt checks. The image summarizes the remaining tests and the service decision that follows them.

Read the whole procedure before you start. The early phases are reversible. The later phases can leave the machine without a display or without a boot entry if you skip a step.

## Scope

This guide covers:

- The `0x08000800` AMD data-fabric sync flood.
- The NVIDIA 535.309.01 package replacement.
- The `pcie_aspm.policy=performance pcie_ports=native` change.
- The rtw89 and NetworkManager power workarounds.
- The halt and poweroff verification.
- The EC reset, the Windows Safe Mode path, and the hardware-service decision.
- The rollback.

It does not cover unrelated Ubuntu problems. It does not replace a backup.

## Safety rules

1. Back up your files before the next reboot.
2. Do not format, reinstall, or delete Windows while diagnosing.
3. Do not run `autoremove`. It can remove the kernel or driver packages you need for recovery.
4. Do not change the UEFI boot order unless a boot entry is actually broken.
5. Change one variable at a time. Record the result before the next change.
6. Use Shut Down, not GUI Restart, while the warm-reboot path is suspect.
7. Keep the verified rollback archive until the machine is stable.
8. Do not publish serial numbers, disk UUIDs, MAC addresses, or Wi-Fi identifiers.

## Phase 0: back up and record the working state

Copy important files to a USB drive or cloud storage. The current Ubuntu session may be stable for hours, but the next reboot can fail.

Record the working state:

```bash
date --iso-8601=seconds
cat /proc/cmdline
uname -r
nvidia-smi --query-gpu=name,driver_version --format=csv,noheader
sudo efibootmgr -v
```

Save the output outside the machine. If the next boot fails, you need to know which kernel, driver, and boot entry worked.

## Phase 1: collect the baseline

Run the read-only collector:

```bash
sudo ./scripts/collect-diagnostics.sh
```

Save the report. At minimum, record:

- The reset-reason counts.
- The current boot's reset marker.
- Every AER line and its device address.
- The `LnkCtl` state for the GPU, Wi-Fi, NVMe, and their root ports.
- The `_OSC` line.
- The NTFS volume state.
- The UEFI boot order.

If the machine cannot boot far enough to run the collector, use a live USB. Do not mount the Windows partition read-write.

## Phase 2: firmware and OS checks

Check the BIOS version:

```bash
cat /sys/class/dmi/id/bios_version
cat /sys/class/dmi/id/bios_date
```

BIOS 306 (2026-03-19) was the latest ASUS release for this model during the repair. Do not install a BIOS from a different model.

Check the SSD firmware:

```bash
sudo fwupdmgr get-devices
```

The Micron SSD was already at V8MA000. A firmware update is worth checking, but it was not the cause here.

Check the kernel and the installed kernels:

```bash
uname -r
dpkg -l 'linux-image-*' | awk '/^ii/{print $2, $3}'
ls -1 /boot/vmlinuz-*
```

Kernel 7.0.0-43-generic was the working kernel. Kernel 44 was installed during the investigation and later purged. The flood occurred on both, so the kernel version is not the root cause.

## Phase 3: use NVIDIA 535.309.01 and no other driver

> **Use NVIDIA 535.309.01 only.** The final configuration has 16 packages of `535.309.01-0ubuntu0.24.04.1`, all held. No other NVIDIA driver is installed or active. Do not switch to 580, 595, the `-open` variant, a PPA, GSP firmware, or a runfile installer to chase the flood.

The machine entered a boot loop with NVIDIA 580.196.07. The verified rollback was 580.178.04. Both produced `BadTLP` errors. The driver replacement reduced the driver-level failures but did not stop the flood.

The working set was the official Ubuntu package `535.309.01-0ubuntu0.24.04.1`, 16 packages, all held. No PPA. No `-open` variant. No GSP firmware.

The 16 packages:

```
libnvidia-cfg1-535
libnvidia-common-535
libnvidia-compute-535
libnvidia-decode-535
libnvidia-encode-535
libnvidia-extra-535
libnvidia-fbc1-535
libnvidia-gl-535
nvidia-compute-utils-535
nvidia-dkms-535
nvidia-driver-535
nvidia-firmware-535-535.309.01
nvidia-kernel-common-535
nvidia-kernel-source-535
nvidia-utils-535
xserver-xorg-video-nvidia-535
```

Why this exact build:

- The current Noble `535.309.01-0ubuntu0.24.04.2` packages are transition wrappers that pull in 580.
- `535.171.04-0ubuntu2` does not build on kernel 7.0.
- `535.309.01-0ubuntu0.24.04.1` is a genuine Canonical build. All 16 package sizes and SHA-256 values matched Canonical build `32823804`.
- The patched Ubuntu DKMS source built for `7.0.0-43-generic` in isolation before installation.

Check the installed state:

```bash
dpkg-query -W -f='${db:Status-Status} ${Package} ${Version}\n' 'libnvidia-*-535' 'nvidia-*-535' 'nvidia-firmware-535-*' 'xserver-xorg-video-nvidia-535' 2>/dev/null |
  awk '$1 == "installed" { print $2, $3 }' | sort
apt-mark showhold | grep -E 'nvidia|linux-image|linux-headers'
dkms status | grep -i nvidia
nvidia-smi --query-gpu=name,driver_version --format=csv,noheader
```

The case-specific installer is in `scripts/case-specific/install-nvidia-535.sh`. It expects:

- The verified 580.178.04 set installed and held.
- The 16 verified 535 `.deb` files in a stage directory.
- The verified 580.178.04 rollback archive.
- The proprietary NVIDIA blacklist active.

Read it before running it. It is a record of the transaction, not a universal installer. It performs an exact APT simulation, refuses an ambiguous package state, and restores the 580.178.04 set if the transaction fails.

After the install, run the verifier:

```bash
sudo ./scripts/case-specific/verify-nvidia-535.sh pre-reboot
```

Require `RESULT: PASS`. Then restart into the new driver and run it again with `post-reboot`.

If the driver install fails or the machine will not boot, restore the 580.178.04 archive and keep the blacklist active until you can inspect the failure.

## Phase 4: apply the PCIe ASPM and rtw89 fix

The original cmdline had `pcie_aspm=off`. On this firmware that parameter does not disable ASPM. The kernel leaves the policy at `[default]` and the firmware keeps L1/L1SS programmed.

The fix does four things:

1. Removes `pcie_aspm=off`.
2. Adds `pcie_aspm.policy=performance pcie_ports=native pcie_ecrc=on`.
3. Disables rtw89 ASPM, CLKREQ, and power save.
4. Disables NetworkManager Wi-Fi powersave.

Preview it:

```bash
sudo ./scripts/apply-syncflood-fix.sh --dry-run
```

Apply it:

```bash
sudo ./scripts/apply-syncflood-fix.sh
```

Expected last line:

```
OK: sync-flood fix staged; grub.cfg checked; <kernel> initramfs regenerated.
```

The script backs up `/etc/default/grub`, `/boot/grub/grub.cfg`, and the two config files under `$HOME/FA506NCR-diagnostics/backups-<stamp>/`. It runs `update-grub` and `grub-script-check`, verifies the generated entry for the running kernel, and restores the backup if any step fails. It does not change the GRUB menu layout, the kernel packages, the NVIDIA packages, the UEFI variables, or Windows.

The expected cmdline after the next boot:

```
... ro panic=0 processor.max_cstate=2 nvme_core.default_ps_max_latency_us=0 reboot=pci pcie_aspm.policy=performance pcie_ports=native pcie_ecrc=on
```

Optional: remove `quiet splash nomodeset` if you want to see the boot messages. That was a separate manual edit in this case. The permanent fix does not depend on it.

## Phase 5: first boot and configuration check

Reboot once:

```bash
sudo systemctl reboot
```

This reboot still runs the old shutdown path. It can flood. If it does, hold the power button until the machine is off, wait ten seconds, and power on. The new parameters apply to the next boot.

After the desktop appears:

```bash
sudo ./scripts/check-syncflood-fix.sh
```

Expected result on the first run:

```
RESULT: CONFIG OK (shutdown verdict pending)
```

The `0x08000800` line in that report belongs to the reboot into the current boot. It is the baseline. Judge the next transition, not this one.

If the check reports `FAIL`, stop. Do not run the halt or poweroff tests. Fix the failed item first. A required link that still shows `ASPM L1 Enabled` means the policy did not take effect.

## Phase 6: halt and poweroff tests

Save your work. Unplug non-essential peripherals.

Halt first:

```bash
sudo systemctl halt
```

Wait for the machine to stop. If it halts but does not power off, hold the power button until it is off, wait ten seconds, and power on.

Run the check again:

```bash
sudo ./scripts/check-syncflood-fix.sh
```

Expected:

```
RESULT: PASS (the transition out of the fixed boot was clean)
```

Then test ACPI S5:

```bash
sudo systemctl poweroff
```

Power on and run the check once more. Expected: `RESULT: PASS`.

If halt is clean but poweroff floods, the remaining fault is in the BIOS ACPI S5 path. If both flood, the ASPM change did not hold.

In this case, the halt at 15:57 was clean, the next boot reported `0x00300800`, and the verifier returned `PASS=18 FAIL=0 WARN=2`. The warm reboot at 16:06 still flooded. That split the problem: S5 was fixed, boot and warm reboot were not.

## Phase 7: when warm reboot still floods

Do these tests one at a time. Record the reset reason after each one. Stop if the machine stops booting reliably.

### 7.1 Keep the GPU link out of D3cold

Set `d3cold_allowed=0` on the GPU and its root port for one test:

```bash
for d in 0000:01:00.0 0000:00:01.1; do
  echo 0 | sudo tee "/sys/bus/pci/devices/$d/d3cold_allowed"
done
```

Then run one controlled reboot. This change is temporary and disappears on reboot.

To make it persistent, add a udev rule:

```bash
sudo tee /etc/udev/rules.d/80-nvidia-d3cold.rules >/dev/null <<'EOF'
ACTION=="add", SUBSYSTEM=="pci", KERNEL=="0000:01:00.0", ATTR{d3cold_allowed}="0"
ACTION=="add", SUBSYSTEM=="pci", KERNEL=="0000:00:01.1", ATTR{d3cold_allowed}="0"
EOF

sudo udevadm control --reload
sudo update-initramfs -u -k "$(uname -r)"
```

Remove the rule if it does not help. It was not tested before the hardware-service decision in this case.

### 7.2 Unload the NVIDIA driver before reboot

This tests whether the driver's shutdown or unbind path triggers the flood.

```bash
sudo systemctl isolate multi-user.target
sudo modprobe -r nvidia_drm nvidia_modeset nvidia_uvm nvidia
sudo systemctl reboot
```

The display may go dark after the module unload. Run it from a TTY or an SSH session if you have one. If `modprobe -r` reports that a module is in use, stop the display manager first.

If the machine reboots cleanly with the driver unloaded, the flood is in the driver shutdown path. That is still a link-level problem, but it gives you a safe way to reboot while you arrange service.

### 7.3 Boot once with the NVIDIA driver blacklisted

At the GRUB menu, highlight Ubuntu and press `e`. On the line that starts with `linux`, append:

```
modprobe.blacklist=nvidia,nvidia_drm,nvidia_modeset,nvidia_uvm
```

Press `Ctrl+X` or `F10` to boot. This edit is temporary and is not saved.

If the machine boots reliably with the driver blacklisted, the driver is involved in the boot path. It does not prove the link is healthy. The AER errors at idle already showed the link is not healthy.

### 7.4 Link speed and BIOS settings

Check whether the BIOS exposes a PCIe link-speed setting or a power-saving option. This model did not expose a useful one.

Do not use `setpci` to force a link speed unless you have a recovery path. A wrong value can leave the dGPU, and therefore the only display, unusable.

### 7.5 EC reset

The embedded controller can hold a bad power state across warm reboots.

1. Shut down the machine.
2. Unplug the charger and all peripherals.
3. Hold the power button for 40 seconds.
4. Plug the charger back in.
5. Wait 5 seconds.
6. Power on.
7. Try one boot. Record the reset reason.

If the EC reset fixes the boot, repeat the halt and poweroff tests before you trust it. If it does not, move to the Windows path and the service decision.

## Phase 8: Windows Automatic Repair

The NTFS volume was clean. Automatic Repair was not caused by a dirty filesystem. The same GPU link is the prime suspect because Windows also loads the NVIDIA driver during boot.

### 8.1 Boot into Safe Mode

At the Automatic Repair screen:

1. Choose **Advanced options**.
2. Choose **Troubleshoot**.
3. Choose **Advanced options**.
4. Choose **Startup Settings**.
5. Choose **Restart**.
6. Press **4** for Safe Mode or **5** for Safe Mode with Networking.

Safe Mode does not load the NVIDIA driver. If Windows boots in Safe Mode, the Windows installation and the boot files are intact. The failure is in the normal driver or GPU path.

### 8.2 Disable Fast Startup and the NVIDIA GPU

In Safe Mode:

```cmd
powercfg /h off
```

That disables hibernation and Fast Startup, so every shutdown is a real S5.

Then open Device Manager, expand **Display adapters**, right-click the NVIDIA GPU, and choose **Disable device**. This is reversible. Re-enable it only after the link is repaired.

Restart. If Windows boots normally with the GPU disabled, the NVIDIA driver or the GPU link is confirmed as the Windows failure point.

### 8.3 If Safe Mode also fails

Use a Windows recovery USB. Do not format the Windows partition.

From the recovery command prompt:

```cmd
chkdsk C: /f /r
sfc /scannow
dism /online /cleanup-image /restorehealth
bootrec /scanos
bootrec /rebuildbcd
```

On UEFI systems, `bootrec /fixboot` can fail with access denied. Rebuild the EFI files with `bcdboot` instead. Mount the EFI system partition first:

```cmd
diskpart
list volume
select volume <EFI partition number>
assign letter=S
exit
bcdboot C:\Windows /s S: /f UEFI
```

Replace `<EFI partition number>` with the actual number. Do not delete or format any partition.

If `chkdsk` finds and fixes errors, run the boot repair again. If the boot files are intact and Windows still fails in normal mode, the GPU link remains the prime suspect.

## Phase 9: hardware service decision

Treat this as a hardware case when:

- AER `BadTLP` or `RxErr` appears at idle, without a GPU workload.
- The errors persist after the EC reset.
- The errors persist with the NVIDIA driver blacklisted.
- Windows fails in normal mode but works in Safe Mode with the GPU disabled.
- The laptop has no iGPU, so the failing link is the only display path.

In this case the idle AER errors met the first condition. The EC reset, Safe Mode, and driver-blacklist tests were still pending when this report was written. The laptop has no iGPU, so the service decision rests on the idle link errors plus the failed Windows boot.

When you contact ASUS:

- State the model, BIOS version, and the exact reset reason `0x08000800`.
- Include the AER lines with device `01:00.0` and root port `00:01.1`.
- State that the NTFS volume is clean and Windows still enters Automatic Repair.
- List the tests already done: EC reset, Safe Mode, driver blacklist, ASPM policy.
- Ask for mainboard and GPU inspection, not another OS reinstall.
- Keep Windows installed. It is part of the recovery and warranty path.

A ready-to-send request is in `docs/ASUS-SERVICE.md`.

## Phase 10: rollback

### Roll back the ASPM and rtw89 change

Find the newest backup:

```bash
ls -1dt "$HOME/FA506NCR-diagnostics"/backups-*/ | head -n 1
```

Restore it:

```bash
latest=$(ls -1dt "$HOME/FA506NCR-diagnostics"/backups-*/ | head -n 1)
sudo cp "${latest}grub.default.bak" /etc/default/grub

# Restore the previous files if they existed, otherwise remove the new ones.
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
```

Reboot with Shut Down if the warm reboot path is still failing.

### Roll back the NVIDIA driver

Only do this if you need the previous driver for a specific reason. The 580.178.04 set also flooded, so it is not a fix.

The case-specific installer restores the 580.178.04 archive automatically if the transaction fails. For a manual rollback, use the archive's `SHA256SUMS` and the package names in `scripts/case-specific/verify-nvidia-535.sh`.

Do not run `autoremove` during the rollback. Do not remove the kernel headers or the DKMS build tools.

## Appendix A: the 16 NVIDIA 535 packages

```
libnvidia-cfg1-535
libnvidia-common-535
libnvidia-compute-535
libnvidia-decode-535
libnvidia-encode-535
libnvidia-extra-535
libnvidia-fbc1-535
libnvidia-gl-535
nvidia-compute-utils-535
nvidia-dkms-535
nvidia-driver-535
nvidia-firmware-535-535.309.01
nvidia-kernel-common-535
nvidia-kernel-source-535
nvidia-utils-535
xserver-xorg-video-nvidia-535
```

Version: `535.309.01-0ubuntu0.24.04.1`. All 16 held.

## Appendix B: do not do these

- Do not run `autoremove`.
- Do not format or reinstall Ubuntu or Windows.
- Do not delete the Windows partition or the EFI partition.
- Do not change the UEFI boot order while both entries are present.
- Do not add a PPA or use the `-open` driver to chase the flood.
- Do not re-add `pcie_aspm=off`; it did not disable the hardware.
- Do not reinstall kernel 44 unless you have a tested reason.
- Do not keep rebooting after a flood. Each reset can damage the Windows boot files.
- Do not publish your serial number or disk UUID in a public issue.

## Appendix C: change log template

Record every change:

```
date:
kernel:
driver:
change:
expected result:
reset reason on next boot:
AER lines:
halt result:
poweroff result:
next action:
```

One change per line. One variable per test. The log is what lets you tell a real fix from a cold-boot coincidence.
