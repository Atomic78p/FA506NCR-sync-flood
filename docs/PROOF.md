# Proof images

These images are rendered from command output and kernel log lines captured on the affected machine on 2026-12-11. They are not mockups, illustrations, or AI-generated pictures. The rendering only adds a terminal frame, colour, and line wrapping. The text inside each card is the captured text.

Hostnames, the home path, disk and partition identifiers, and MAC addresses are redacted. Redactions are marked `<redacted>`.

Two limits:

- A rendered terminal card is evidence of what the machine printed. It is not a photograph of the screen. If a support agent requires an unedited screenshot, run the same command and photograph the screen.
- The Windows Automatic Repair screen cannot be captured from Ubuntu. That one needs a phone photo.

For explanatory diagrams rather than captured output, see [DIAGRAMS.md](DIAGRAMS.md). Those images explain the mechanism; the cards on this page prove the values.

## 01 - Reset reason markers

![Reset reason markers](proof/01-reset-reasons.png)

Source:

```bash
zgrep -a -h 'Previous system reset reason' /var/log/kern.log* | wc -l
zgrep -a -h 'Linux version ' /var/log/kern.log* | wc -l
zgrep -a -h 'Previous system reset reason' /var/log/kern.log* |
  sed -E 's/.*\[(0x[0-9a-fA-F]+)\]: (.*)/\1  \2/' | sort | uniq -c | sort -rn
```

Shows: 107 recorded resets. 95 are `0x08000800`, the AMD data fabric sync flood. 6 are software resets and 3 are ACPI power transitions. The logs cover 104 kernel boot segments.

## 02 - AER errors while idle

![AER errors while idle](proof/02-aer-idle.png)

Source:

```bash
grep -a '2026-12-11T16:20:4' /var/log/kern.log |
  grep -aE 'BadTLP|Correctable|Bus Error'
nvidia-smi --query-gpu=name,pstate,power.draw,temperature.gpu --format=csv,noheader
```

Shows: correctable `BadTLP` errors from the NVIDIA GPU `0000:01:00.0` through root port `0000:00:01.1`, 22 seconds after a clean boot. At that moment `nvidia-smi` reports P8 and about 4.4 W. The GPU is idle, not under load.

## 03 - ASPM disabled on every link

![ASPM state](proof/03-aspm-links.png)

Source: the `check-syncflood-fix.sh` log from the clean halt at 16:02, filtered to the policy line, the six endpoint results, and the summary.

Shows: the kernel policy is `[performance]`, and ASPM is disabled on the GPU, the GPU root port, the Wi-Fi card, the Wi-Fi root port, the NVMe, and the NVMe root port. `d3cold_allowed` remains 1; the fix does not change it.

## 04 - NVIDIA 535 only

![NVIDIA 535 inventory](proof/04-driver-535.png)

Source:

```bash
dpkg-query -W -f='${db:Status-Status} ${Package} ${Version}\n' \
  'libnvidia-*-535' 'nvidia-*-535' 'nvidia-firmware-535-*' \
  'xserver-xorg-video-nvidia-535' | awk '$1=="installed"' | sort
apt-mark showhold | grep -c nvidia
dpkg-query -W -f='${db:Status-Status} ${Package}\n' 'nvidia-*-580' 'libnvidia-*-580' |
  awk '$1=="installed"' | wc -l
dkms status | grep -i nvidia
nvidia-smi --query-gpu=name,driver_version --format=csv,noheader
```

Shows: 16 installed 535 packages, all held. Zero installed 580 packages. DKMS built for `7.0.0-43-generic`. `nvidia-smi` reports `535.309.01`.

## 05 - UEFI order and Windows NTFS state

![UEFI and NTFS](proof/05-uefi-ntfs.png)

Source:

```bash
sudo efibootmgr
sudo ntfsinfo -m /dev/nvme0n1p3 | grep -E 'Volume (State|Flags|Version)'
```

Shows: `Boot0001` is Ubuntu, `Boot0002` is Windows Boot Manager, and Ubuntu is current. The Windows volume state is 91 with flags `0x0000`, which means the NTFS volume is clean. Windows still enters Automatic Repair, so the trigger is not a dirty filesystem.

## 06 - Clean halt verifier

![Clean halt verifier](proof/06-verifier-pass.png)

Source: `check-syncflood-fix-20261211-160211.log`, filtered to the result lines and the summary.

Shows: after the fix, a clean halt passed 18 checks with 0 failures and 2 warnings. The previous transition was `0x00300800`, an ACPI power event, not a sync flood. The two warnings are expected: the Wi-Fi module was not loaded at that moment, and `pcie_ecrc=on` is not a recognized parameter on kernel 7.0.0-43.

## What these images do not prove

They do not prove the machine is fixed. The same machine flooded `0x08000800` again on the next warm reboot at 16:06, with AER errors immediately before the flood. The images document the state of the machine at the times shown.

The case record and the next steps are in [HOW-TO-CHECK.md](HOW-TO-CHECK.md), [HOW-TO-FIX.md](HOW-TO-FIX.md), and [TIMELINE.md](TIMELINE.md).
