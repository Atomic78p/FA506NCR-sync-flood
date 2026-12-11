#!/usr/bin/env bash
# apply-syncflood-fix.sh - FA506NCR 0x08000800 sync-flood mitigation.
#
# Evidence this change is based on (2026-12-11):
#   - 95 of 107 recorded resets are 0x08000800 "data fabric sync flood".
#     The clean values are 0x00080800 (software reset) / 0x00300800 (ACPI).
#   - The flood happens on boot, warm reboot, and the final ACPI S5/reboot
#     power transition.
#   - /proc/cmdline had pcie_aspm=off, but on this BIOS that parameter means
#     "do not touch firmware ASPM"; the kernel policy stays [default] and
#     firmware L1/L1SS remains programmed.
#   - The RTL8852BE (rtw89) runs with ASPM/CLKREQ/PS enabled and is a known
#     AMD-laptop power-transition offender.
#   - _OSC reported "not requesting OS control", so AER was firmware-first.
#
# Changes (all reversible; backups kept under $DIAG/backups-<stamp>/):
#   1. GRUB: remove pcie_aspm=off; add pcie_aspm.policy=performance
#      (actually clears ASPM L1/L1SS), pcie_ports=native, pcie_ecrc=on.
#   2. /etc/modprobe.d/70-rtw89-power.conf: disable rtw89 ASPM/CLKREQ/PS.
#   3. /etc/NetworkManager/conf.d/zz-disable-wifi-powersave.conf.
#   4. Regenerate GRUB + initramfs for the running kernel; verify the entry.
#   5. Save a pre-reboot snapshot with the current LnkCtl ASPM state.
#
# Does NOT touch: kernel packages, NVIDIA packages, UEFI boot order, Windows,
# or /boot contents other than regenerating the initramfs for this kernel.
#
# Usage:
#   ./apply-syncflood-fix.sh --dry-run
#   sudo ./apply-syncflood-fix.sh
#
# The diagnostic output directory defaults to $HOME/FA506NCR-diagnostics.
# Override with DIAG=/some/path. Override the kernel with KERNEL=....

set -euo pipefail

DIAG=${DIAG:-"$HOME/FA506NCR-diagnostics"}
GRUB=/etc/default/grub
GRUB_CFG=/boot/grub/grub.cfg
RTW89=/etc/modprobe.d/70-rtw89-power.conf
NM=/etc/NetworkManager/conf.d/zz-disable-wifi-powersave.conf
KERNEL=${KERNEL:-$(uname -r)}
STAMP=$(date +%Y%m%d-%H%M%S)
BAK_DIR="$DIAG/backups-$STAMP"
SNAP="$DIAG/pre-fix-snapshot-$STAMP.txt"
DRY_RUN=0

if [[ ${1:-} == --dry-run ]]; then
  DRY_RUN=1
elif [[ $# -gt 0 ]]; then
  echo "usage: $0 [--dry-run]" >&2
  exit 2
fi

if [[ $DRY_RUN -eq 0 && $EUID -ne 0 ]]; then
  echo "ERROR: run as root: sudo $0" >&2
  exit 1
fi

[[ -f "$GRUB" ]] || { echo "ERROR: missing $GRUB" >&2; exit 1; }
[[ -d "/lib/modules/$KERNEL" ]] || { echo "ERROR: no /lib/modules/$KERNEL" >&2; exit 1; }

mkdir -p "$DIAG"

edit_grub() {
  local file=$1
  python3 - "$file" <<'PY'
import pathlib
import re
import sys

path = pathlib.Path(sys.argv[1])
text = path.read_text()
m = re.search(r'^GRUB_CMDLINE_LINUX_DEFAULT="([^"]*)"', text, re.M)
if not m:
    sys.exit("GRUB_CMDLINE_LINUX_DEFAULT not found")

before = m.group(1).split()
args = [a for a in before if a != "pcie_aspm=off"]
for arg in (
    "pcie_aspm.policy=performance",
    "pcie_ports=native",
    "pcie_ecrc=on",
):
    if arg not in args:
        args.append(arg)

new_line = 'GRUB_CMDLINE_LINUX_DEFAULT="' + " ".join(args) + '"'
path.write_text(text[:m.start()] + new_line + text[m.end():])
print("old:", " ".join(before))
print("new:", " ".join(args))
PY
}

RTW89_BODY='options rtw89_pci disable_aspm_l1=y disable_aspm_l1ss=y disable_clkreq=y
options rtw89_core disable_ps_mode=y'
NM_BODY='[connection]
wifi.powersave = 2'

if [[ $DRY_RUN -eq 1 ]]; then
  tmp=$(mktemp "${TMPDIR:-/tmp}/grub-syncflood-dry-run.XXXXXX")
  cp "$GRUB" "$tmp"
  echo "--- GRUB before ---"
  grep -n '^GRUB_CMDLINE_LINUX_DEFAULT=' "$GRUB"
  echo "--- GRUB edit on a temporary copy ---"
  edit_grub "$tmp"
  echo "--- GRUB diff ---"
  diff -u "$GRUB" "$tmp" || true
  rm -f "$tmp"
  echo
  echo "--- would write $RTW89 ---"
  printf '%s\n' "$RTW89_BODY"
  echo
  echo "--- would write $NM ---"
  printf '%s\n' "$NM_BODY"
  echo
  echo "DRY RUN: no files changed"
  exit 0
fi

mkdir -p "$BAK_DIR"
cp -a "$GRUB" "$BAK_DIR/grub.default.bak"
cp -a "$GRUB_CFG" "$BAK_DIR/grub.cfg.bak"
[[ -f "$RTW89" ]] && cp -a "$RTW89" "$BAK_DIR/70-rtw89-power.conf.bak" || true
[[ -f "$NM" ]] && cp -a "$NM" "$BAK_DIR/zz-disable-wifi-powersave.conf.bak" || true
echo "backups: $BAK_DIR"

menu_titles() {
  grep -E '^[[:space:]]*(menuentry|submenu) ' "$GRUB_CFG" 2>/dev/null |
    sed -E "s/^[[:space:]]*(menuentry|submenu)[[:space:]]+'([^']*)'.*/\2/" |
    sort || true
}

entries_before=$(menu_titles)

restore_and_regenerate() {
  echo "restoring configuration and regenerating GRUB/initramfs" >&2
  cp -a "$BAK_DIR/grub.default.bak" "$GRUB"
  if [[ -f "$BAK_DIR/70-rtw89-power.conf.bak" ]]; then
    cp -a "$BAK_DIR/70-rtw89-power.conf.bak" "$RTW89"
  else
    rm -f "$RTW89"
  fi
  if [[ -f "$BAK_DIR/zz-disable-wifi-powersave.conf.bak" ]]; then
    cp -a "$BAK_DIR/zz-disable-wifi-powersave.conf.bak" "$NM"
  else
    rm -f "$NM"
  fi
  if [[ -f "$BAK_DIR/grub.cfg.bak" ]]; then
    cp -a "$BAK_DIR/grub.cfg.bak" "$GRUB_CFG"
  else
    update-grub >/dev/null 2>&1 || true
  fi
  update-initramfs -u -k "$KERNEL" >/dev/null 2>&1 || true
}

if ! edit_grub "$GRUB"; then
  restore_and_regenerate
  exit 1
fi

printf '%s\n' "$RTW89_BODY" > "$RTW89"
printf '%s\n' "$NM_BODY" > "$NM"
chmod 0644 "$RTW89" "$NM"

echo "--- /etc/default/grub now ---"
grep -n '^GRUB_CMDLINE_LINUX_DEFAULT=' "$GRUB"

if ! update-grub; then
  restore_and_regenerate
  exit 1
fi

if ! grub-script-check "$GRUB_CFG"; then
  restore_and_regenerate
  exit 1
fi

entries_after=$(menu_titles)
if [[ "$entries_before" != "$entries_after" ]]; then
  echo "ERROR: generated grub.cfg changed the GRUB menu layout" >&2
  diff -u <(printf '%s\n' "$entries_before") <(printf '%s\n' "$entries_after") >&2 || true
  restore_and_regenerate
  exit 1
fi

entry=$(awk -v kernel="$KERNEL" '
  /^menuentry / { in_entry = 1; next }
  in_entry && /^[[:space:]]*linux[[:space:]]/ {
    if (index($0, kernel)) { print; exit }
    in_entry = 0
  }
' "$GRUB_CFG")

if [[ -z "$entry" ]]; then
  echo "ERROR: could not find the $KERNEL linux line in $GRUB_CFG" >&2
  restore_and_regenerate
  exit 1
fi

missing=0
for arg in pcie_aspm.policy=performance pcie_ports=native pcie_ecrc=on; do
  if ! grep -Fq -- "$arg" <<<"$entry"; then
    echo "ERROR: generated $KERNEL entry is missing $arg" >&2
    missing=1
  fi
done
if grep -Fq -- 'pcie_aspm=off' <<<"$entry"; then
  echo "ERROR: generated $KERNEL entry still contains pcie_aspm=off" >&2
  missing=1
fi
if [[ $missing -ne 0 ]]; then
  restore_and_regenerate
  exit 1
fi

if ! update-initramfs -u -k "$KERNEL"; then
  restore_and_regenerate
  exit 1
fi

{
  echo "FA506NCR pre-fix snapshot"
  echo "date: $(date --iso-8601=seconds)"
  echo "kernel: $(uname -r)"
  echo "boot_id: $(cat /proc/sys/kernel/random/boot_id)"
  echo
  echo "== /proc/cmdline (before reboot) =="
  cat /proc/cmdline
  echo
  echo "== pcie_aspm policy (before reboot) =="
  cat /sys/module/pcie_aspm/parameters/policy 2>/dev/null || true
  echo
  echo "== rtw89 parameters (before reboot) =="
  for f in /sys/module/rtw89_pci/parameters/* /sys/module/rtw89_core/parameters/*; do
    [[ -e "$f" ]] && echo "$(basename "$f")=$(cat "$f" 2>/dev/null)"
  done
  echo
  echo "== link state per endpoint (before reboot) =="
  lspci -vv 2>/dev/null | awk '
    /^[0-9a-f][0-9a-f]:[0-9a-f][0-9a-f]\.[0-9a-f]/ { dev=$0; cap=""; ctl=""; next }
    /LnkCap:/ { cap=$0 }
    /LnkCtl:/ { ctl=$0; print dev; print "  " cap; print "  " ctl; print "" }
  '
  echo
  echo "== previous reset reason lines (before reboot) =="
  grep -a "Previous system reset reason" /var/log/kern.log 2>/dev/null | tail -n 6 || true
} > "$SNAP" 2>&1
chmod 0644 "$SNAP"

echo "--- generated $KERNEL linux line ---"
echo "$entry"
echo "snapshot: $SNAP"
echo "OK: sync-flood fix staged; grub.cfg checked; $KERNEL initramfs regenerated."
echo
echo "Next: reboot once. That reboot still runs the OLD shutdown path;"
echo "the new ASPM policy takes effect on the new boot."
echo "If it bootloops, cold power cycle, then check the next boot."
echo "After the reboot run:"
echo "  sudo $(dirname "$0")/check-syncflood-fix.sh"
echo "Then run the halt and poweroff tests from docs/POST-REBOOT-CHECK.md."
