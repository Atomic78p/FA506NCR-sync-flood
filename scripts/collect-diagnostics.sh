#!/usr/bin/env bash
# collect-diagnostics.sh - read-only evidence collector for the FA506NCR
# 0x08000800 data-fabric sync-flood case.
#
# Usage:
#   ./scripts/collect-diagnostics.sh
#   sudo ./scripts/collect-diagnostics.sh
#
# Root is needed for dmesg, full lspci capability data, and the NTFS state.
# The script changes nothing. It writes one timestamped report under
# $HOME/FA506NCR-diagnostics (override with DIAG=/some/path).
#
# The report can contain disk UUIDs, PCI addresses, and EFI partition GUIDs.
# Review it before posting it publicly.

set -uo pipefail

DIAG=${DIAG:-"$HOME/FA506NCR-diagnostics"}
STAMP=$(date +%Y%m%d-%H%M%S)
OUT="$DIAG/fa506ncr-diagnostics-$STAMP.txt"
mkdir -p "$DIAG"

if [[ $EUID -ne 0 ]]; then
  echo "WARN: run with sudo for dmesg, lspci -vv, and NTFS state" >&2
fi

exec > >(tee "$OUT") 2>&1

section() {
  printf '\n========================================================================\n'
  printf '%s\n' "$*"
  printf '%s\n' '========================================================================'
}

section "FA506NCR diagnostic report"
echo "date:    $(date --iso-8601=seconds)"
echo "boot_id: $(cat /proc/sys/kernel/random/boot_id 2>/dev/null || echo unknown)"
echo "uptime:  $(uptime -p 2>/dev/null || uptime)"
echo "user:    uid $(id -u)"
echo "report:  ${OUT/#$HOME/\~}"

section "System identity"
echo "vendor:  $(cat /sys/class/dmi/id/sys_vendor 2>/dev/null || echo unknown)"
echo "product: $(cat /sys/class/dmi/id/product_name 2>/dev/null || echo unknown)"
echo "board:   $(cat /sys/class/dmi/id/board_name 2>/dev/null || echo unknown)"
echo "bios:    $(cat /sys/class/dmi/id/bios_version 2>/dev/null || echo unknown)"
echo "bios date: $(cat /sys/class/dmi/id/bios_date 2>/dev/null || echo unknown)"
echo "kernel:  $(uname -r)"
echo "distro:  $( . /etc/os-release 2>/dev/null && echo "$PRETTY_NAME" || echo unknown)"
echo "arch:    $(uname -m)"

section "Kernel command line"
cat /proc/cmdline

section "AMD reset reasons across retained kernel logs"
echo "-- counts --"
if compgen -G '/var/log/kern.log*' >/dev/null; then
  zgrep -a -h 'Previous system reset reason' /var/log/kern.log* 2>/dev/null |
    sed -E 's/.*\[(0x[0-9a-fA-F]+)\]: (.*)/\1 | \2/' |
    sort | uniq -c | sort -rn
else
  echo "no /var/log/kern.log* files"
fi
echo
echo "-- total reset markers --"
zgrep -a -h 'Previous system reset reason' /var/log/kern.log* 2>/dev/null | wc -l
echo "-- total kernel boot segments --"
zgrep -a -h 'Linux version ' /var/log/kern.log* 2>/dev/null | wc -l

section "AMD reset reason for the current boot"
dmesg 2>/dev/null | grep -a 'Previous system reset reason' || echo "none in dmesg"

section "AER and PCIe errors in the current boot"
dmesg 2>/dev/null |
  grep -aiE 'AER|PCIe Bus Error|BadTLP|BadDLLP|RxErr|Corrected error|Uncorrected error' |
  tail -n 60 ||
  echo "none"

section "AER ratelimit / suppression notices"
dmesg 2>/dev/null | grep -ai 'aer_ratelimit' | tail -n 10 || echo "none"

section "PCIe ASPM policy"
cat /sys/module/pcie_aspm/parameters/policy 2>/dev/null || echo "pcie_aspm policy not readable"

section "PCIe link state for the GPU, Wi-Fi, NVMe, and root ports"
for bdf in 0000:01:00.0 0000:00:01.1 0000:03:00.0 0000:00:02.2 0000:04:00.0 0000:00:02.4; do
  echo "--- $bdf ---"
  if ! lspci -s "$bdf" >/dev/null 2>&1; then
    echo "device not present"
    continue
  fi
  lspci -s "$bdf" 2>/dev/null
  lspci -vv -s "$bdf" 2>/dev/null | grep -E 'LnkCap:|LnkCtl:|CESta:|UESta:' || true
  echo "current_link_speed: $(cat "/sys/bus/pci/devices/$bdf/current_link_speed" 2>/dev/null || echo unknown)"
  echo "current_link_width: $(cat "/sys/bus/pci/devices/$bdf/current_link_width" 2>/dev/null || echo unknown)"
  echo "max_link_speed:     $(cat "/sys/bus/pci/devices/$bdf/max_link_speed" 2>/dev/null || echo unknown)"
  echo "max_link_width:     $(cat "/sys/bus/pci/devices/$bdf/max_link_width" 2>/dev/null || echo unknown)"
  echo "d3cold_allowed:     $(cat "/sys/bus/pci/devices/$bdf/d3cold_allowed" 2>/dev/null || echo unknown)"
done

section "PCIe _OSC negotiation"
dmesg 2>/dev/null | grep -a '_OSC' | head -n 10 || echo "no _OSC lines"

section "ECRC messages"
dmesg 2>/dev/null | grep -ai 'ecrc' | head -n 10 || echo "no ECRC messages"

section "rtw89 RTL8852BE parameters"
if lsmod 2>/dev/null | grep -q '^rtw89'; then
  for f in /sys/module/rtw89_pci/parameters/* /sys/module/rtw89_core/parameters/*; do
    [[ -e "$f" ]] && echo "$(basename "$f")=$(cat "$f" 2>/dev/null)"
  done
else
  echo "rtw89 modules are not loaded"
fi
echo
echo "-- modprobe config --"
cat /etc/modprobe.d/70-rtw89-power.conf 2>/dev/null || echo "70-rtw89-power.conf not present"
echo
echo "-- NetworkManager powersave config --"
cat /etc/NetworkManager/conf.d/zz-disable-wifi-powersave.conf 2>/dev/null || echo "zz-disable-wifi-powersave.conf not present"

section "NVIDIA state"
if command -v nvidia-smi >/dev/null 2>&1; then
  timeout 20 nvidia-smi \
    --query-gpu=name,driver_version,pstate,power.draw,temperature.gpu,link.gen,link.width \
    --format=csv 2>&1 || echo "nvidia-smi failed"
else
  echo "nvidia-smi is not installed"
fi
echo
echo "-- loaded NVIDIA modules --"
lsmod 2>/dev/null | grep -E '^(nvidia|nouveau)' || echo "none loaded"
echo
echo "-- on-disk module version --"
for k in "$(uname -r)" /lib/modules/*; do
  [[ -d "$k" ]] || continue
  v=$(modinfo -k "$(basename "$k")" -F version nvidia 2>/dev/null || true)
  [[ -n "$v" ]] && echo "$(basename "$k"): $v"
done
echo
echo "-- DKMS --"
dkms status 2>/dev/null | grep -i nvidia || echo "no NVIDIA DKMS entries"
echo
echo "-- PCI driver binding --"
lspci -nnk -s 01:00.0 2>/dev/null || true

section "GRUB configuration"
grep -n '^GRUB_CMDLINE_LINUX_DEFAULT=' /etc/default/grub 2>/dev/null || echo "not readable"
echo
echo "-- generated entry for the running kernel --"
if [[ -r /boot/grub/grub.cfg ]]; then
  awk -v kernel="$(uname -r)" '
    /^menuentry / { in_entry = 1; next }
    in_entry && /^[[:space:]]*linux[[:space:]]/ {
      if (index($0, kernel)) { print; exit }
      in_entry = 0
    }
  ' /boot/grub/grub.cfg
else
  echo "/boot/grub/grub.cfg is not readable without root"
fi

section "UEFI boot entries"
if command -v efibootmgr >/dev/null 2>&1; then
  efibootmgr -v 2>&1 || echo "efibootmgr failed"
else
  echo "efibootmgr is not installed"
fi

section "Block devices and filesystems"
lsblk -o NAME,SIZE,FSTYPE,LABEL,MOUNTPOINTS 2>/dev/null || echo "lsblk failed"
echo
findmnt -no SOURCE,FSTYPE,OPTIONS / 2>/dev/null || true

section "NTFS volume state (read-only)"
if ! command -v ntfsinfo >/dev/null 2>&1; then
  echo "ntfsinfo is not installed (package: ntfs-3g)"
elif [[ $EUID -ne 0 ]]; then
  echo "run with sudo to read the NTFS volume state"
else
  while read -r name fstype; do
    [[ "$fstype" == ntfs ]] || continue
    echo "--- /dev/$name ---"
    ntfsinfo -m "/dev/$name" 2>&1 |
      grep -E 'Volume Name|Volume State|Volume Flags|UUID' || echo "ntfsinfo failed"
  done < <(lsblk -rno NAME,FSTYPE 2>/dev/null)
fi

section "Systemd failed units"
systemctl --failed --no-pager --plain --no-legend 2>/dev/null || true

section "Current boot errors (priority err and above)"
journalctl -b -p err --no-pager 2>/dev/null | tail -n 40 || echo "journal unavailable"

section "Kernel journal note"
if [[ -z "$(journalctl -b -k --no-pager 2>/dev/null)" ]]; then
  echo "journalctl -k is empty; kernel messages are in dmesg and /var/log/kern.log"
else
  echo "journalctl -k has data"
fi

section "Recent boots"
journalctl --list-boots --no-pager 2>/dev/null | tail -n 10 || echo "journal unavailable"

section "End of report"
echo "Review this file for UUIDs, serials, and MAC addresses before sharing."
echo "report: ${OUT/#$HOME/\~}"
