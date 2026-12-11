#!/usr/bin/env bash
# check-syncflood-fix.sh - post-reboot verification for the FA506NCR
# 0x08000800 data-fabric sync-flood mitigation.
#
# Run with sudo:
#   sudo ./scripts/check-syncflood-fix.sh
#
# First run (after the fix reboot): verifies cmdline, ASPM policy, real LnkCtl
# ASPM state, rtw89 workarounds and AER visibility. The AMD reset reason from
# the reboot INTO this boot belongs to the pre-fix shutdown, so it is reported
# but not judged.
#
# Later runs (after a halt or poweroff from the fixed boot): the reset reason
# belongs to that transition and is judged. The script remembers the first
# fixed boot id in check-syncflood-fix.first-boot-id.
#
# Read-only. It changes nothing except writing the log and the first-boot-id
# state file.

set -uo pipefail

DIAG=${DIAG:-"$HOME/FA506NCR-diagnostics"}
STATE="$DIAG/check-syncflood-fix.first-boot-id"
STAMP=$(date +%Y%m%d-%H%M%S)
LOG="$DIAG/check-syncflood-fix-$STAMP.log"
mkdir -p "$DIAG"

PASS=0
FAIL=0
WARN=0

ok()   { PASS=$((PASS + 1)); printf 'PASS  %s\n' "$*"; }
bad()  { FAIL=$((FAIL + 1)); printf 'FAIL  %s\n' "$*"; }
warn() { WARN=$((WARN + 1)); printf 'WARN  %s\n' "$*"; }
info() { printf '      %s\n' "$*"; }
section() {
  printf '\n------------------------------------------------------------------------\n'
  printf '%s\n' "$*"
  printf '%s\n' '------------------------------------------------------------------------'
}

lnkctl_state() {
  # Print the ASPM field of the first LnkCtl line, e.g. "ASPM Disabled".
  lspci -vv -s "$1" 2>/dev/null |
    sed -n 's/^[[:space:]]*LnkCtl:[[:space:]]*//p' |
    head -n 1 |
    cut -d';' -f1 |
    sed -e 's/[[:space:]]*$//'
}

check_link() {
  local bdf=$1 label=$2 required=$3
  local caps ctl state

  caps=$(lspci -vv -s "$bdf" 2>/dev/null | grep -m1 'LnkCap:' || true)
  ctl=$(lspci -vv -s "$bdf" 2>/dev/null | grep -m1 'LnkCtl:' || true)
  state=$(lnkctl_state "$bdf")

  if [[ -z "$ctl" ]]; then
    if [[ "$required" == yes ]]; then
      bad "$label ($bdf): no readable LnkCtl"
    else
      warn "$label ($bdf): no readable LnkCtl"
    fi
    return
  fi

  info "$label ($bdf)"
  [[ -n "$caps" ]] && info "  $caps"
  info "  $ctl"

  case "$state" in
    "ASPM Disabled"|"ASPM not supported")
      ok "$label ($bdf): $state"
      ;;
    *)
      if [[ "$required" == yes ]]; then
        bad "$label ($bdf): ASPM still active: ${state:-unparsed}"
      else
        warn "$label ($bdf): ASPM still active: ${state:-unparsed}"
      fi
      ;;
  esac
}

main() {
  local kernel cmdline policy first_boot current_boot verdict klog
  local reset_hex osc aer ecrc rtw_value module param file snap

  section "FA506NCR sync-flood fix check - $(date --iso-8601=seconds)"
  info "kernel:  $(uname -r)"
  info "boot_id: $(cat /proc/sys/kernel/random/boot_id)"
  info "uptime:  $(uptime -p 2>/dev/null || uptime)"
  info "log:     $LOG"

  # Remember the first fixed boot. A later boot means a later transition.
  current_boot=$(cat /proc/sys/kernel/random/boot_id)
  first_boot=""
  [[ -f "$STATE" ]] && first_boot=$(cat "$STATE")
  verdict=0
  if [[ -n "$first_boot" && "$first_boot" != "$current_boot" ]]; then
    verdict=1
  fi

  section "Boot parameters (must be active, not just staged)"
  cmdline=" $(cat /proc/cmdline) "
  info "cmdline:$cmdline"
  local arg
  for arg in pcie_aspm.policy=performance pcie_ports=native; do
    if [[ "$cmdline" == *" $arg "* ]]; then
      ok "cmdline has $arg"
    else
      bad "cmdline is missing $arg"
    fi
  done
  if [[ "$cmdline" == *" pcie_ecrc=on "* ]]; then
    info "cmdline has pcie_ecrc=on (ignored by kernels that do not know it; AER comes from pcie_ports=native)"
  fi
  if [[ "$cmdline" == *" pcie_aspm=off "* ]]; then
    bad "cmdline still has pcie_aspm=off (it never disabled the hardware)"
  else
    ok "pcie_aspm=off removed"
  fi

  section "ASPM policy"
  policy=$(cat /sys/module/pcie_aspm/parameters/policy 2>/dev/null || true)
  info "policy: $policy"
  if [[ "$policy" == *"[performance]"* ]]; then
    ok "kernel ASPM policy is performance (links should be programmed off)"
  else
    bad "kernel ASPM policy is not performance"
  fi

  section "rtw89 RTL8852BE power-management workarounds"
  if ! lsmod 2>/dev/null | grep -q '^rtw89'; then
    warn "no rtw89 module is loaded (Wi-Fi may be disabled or missing)"
  fi
  for module_param in \
    rtw89_pci:disable_aspm_l1 \
    rtw89_pci:disable_aspm_l1ss \
    rtw89_pci:disable_clkreq \
    rtw89_core:disable_ps_mode
  do
    module=${module_param%%:*}
    param=${module_param##*:}
    file="/sys/module/$module/parameters/$param"
    if [[ -r "$file" ]]; then
      rtw_value=$(cat "$file")
      case "$rtw_value" in
        Y|y|1) ok "$module.$param=$rtw_value" ;;
        *)     bad "$module.$param=$rtw_value (expected Y)" ;;
      esac
    else
      warn "$module.$param is not present"
    fi
  done

  section "PCIe link ASPM state (LnkCtl is the hardware truth)"
  check_link 0000:01:00.0 "NVIDIA RTX 3050 Mobile" yes
  check_link 0000:00:01.1 "GPU root port"          yes
  check_link 0000:03:00.0 "RTL8852BE Wi-Fi"        yes
  check_link 0000:00:02.2 "Wi-Fi root port"        yes
  check_link 0000:04:00.0 "Micron NVMe"            no
  check_link 0000:00:02.4 "NVMe root port"         no

  section "d3cold state (informational; this fix does not change it)"
  local bdf
  for bdf in 0000:01:00.0 0000:00:01.1 0000:03:00.0 0000:00:02.2 0000:04:00.0 0000:00:02.4; do
    file="/sys/bus/pci/devices/$bdf/d3cold_allowed"
    if [[ -r "$file" ]]; then
      info "$bdf d3cold_allowed=$(cat "$file")"
    else
      info "$bdf d3cold_allowed=<missing>"
    fi
  done

  # dmesg is the current boot's kernel ring buffer and does not depend on
  # rsyslog flushing. Fall back to kern.log if dmesg is restricted.
  klog=$(dmesg 2>/dev/null || true)
  if [[ -z "$klog" ]]; then
    warn "dmesg unavailable; falling back to /var/log/kern.log"
    klog=$(cat /var/log/kern.log 2>/dev/null || true)
  fi

  section "Kernel PCIe control and ECRC"
  osc=$(grep -a '_OSC' <<<"$klog" | head -n 8 || true)
  if [[ -n "$osc" ]]; then
    printf '%s\n' "$osc" | while IFS= read -r line; do info "$line"; done
    if grep -q 'not requesting OS control' <<<"$osc"; then
      warn "kernel still says it is not requesting OS control (LnkCtl checks above are authoritative)"
    else
      ok "kernel requested native PCIe control"
    fi
  else
    warn "no _OSC lines found in the kernel log"
  fi

  ecrc=$(grep -ai 'ecrc' <<<"$klog" | head -n 5 || true)
  if [[ -n "$ecrc" ]]; then
    printf '%s\n' "$ecrc" | while IFS= read -r line; do info "$line"; done
    if grep -qi 'Unknown kernel command line.*pcie_ecrc' <<<"$klog"; then
      warn "pcie_ecrc=on is not recognized by kernel $(uname -r); ECRC is not enabled by it"
      info "AER is still active through pcie_ports=native; the parameter can be dropped later."
    fi
  else
    info "no ECRC-specific kernel message (normal on many systems)"
  fi

  section "AER / PCIe errors in this boot"
  aer=$(grep -aE 'PCIe Bus Error|AER:.*(Corrected|Uncorrected|error|Error)|BadTLP|BadDLLP' <<<"$klog" || true)
  if [[ -z "$aer" ]]; then
    ok "no AER/PCIe Bus Error lines in this boot"
  else
    bad "AER/PCIe errors in this boot:"
    printf '%s\n' "$aer" | tail -n 20 | while IFS= read -r line; do info "$line"; done
  fi

  section "AMD reset reason for the transition INTO this boot"
  if grep -q 'Previous system reset reason \[0x08000800\]' <<<"$klog"; then
    reset_hex=0x08000800
    if [[ $verdict -eq 1 ]]; then
      bad "previous transition flooded (0x08000800: data fabric sync flood)"
    else
      warn "previous transition flooded (0x08000800), but that was the pre-fix shutdown"
      info "This is the baseline, not the verdict. Judge the NEXT transition out of this boot."
    fi
  elif grep -qE 'Previous system reset reason \[0x(00080800|00300800)\]' <<<"$klog"; then
    reset_hex=$(sed -n 's/.*Previous system reset reason \[\(0x[0-9a-fA-F]*\)\].*/\1/p' <<<"$klog" | head -n 1)
    if [[ $verdict -eq 1 ]]; then
      ok "previous transition was clean ($reset_hex)"
    else
      info "previous transition was clean ($reset_hex)"
    fi
  elif grep -q 'Previous system reset reason' <<<"$klog"; then
    reset_hex=$(sed -n 's/.*Previous system reset reason \[\(0x[0-9a-fA-F]*\)\].*/\1/p' <<<"$klog" | head -n 1)
    warn "unknown reset reason $reset_hex"
  else
    info "no reset-reason line (cold power-on or clean S5)"
  fi

  section "NVIDIA sanity (the PCIe change must not break the GPU)"
  if command -v nvidia-smi >/dev/null 2>&1; then
    local gpu
    if gpu=$(timeout 20 nvidia-smi --query-gpu=name,driver_version --format=csv,noheader 2>&1); then
      ok "nvidia-smi: $gpu"
    else
      bad "nvidia-smi failed: $gpu"
    fi
  else
    warn "nvidia-smi is not installed"
  fi

  section "Pre-fix snapshot for comparison"
  snap=$(ls -1t "$DIAG"/pre-fix-snapshot-*.txt 2>/dev/null | head -n 1 || true)
  if [[ -n "$snap" ]]; then
    info "snapshot: $snap"
    sed -n '/== link state per endpoint/,/== previous reset reason/p' "$snap" |
      head -n 40 | while IFS= read -r line; do info "$line"; done
  else
    info "no pre-fix snapshot found"
  fi

  section "Recent previous-boot userspace tail (context only)"
  if journalctl -b -1 --no-pager -o short-precise >/dev/null 2>&1; then
    journalctl -b -1 --no-pager -o short-precise 2>/dev/null |
      tail -n 10 | while IFS= read -r line; do info "$line"; done
  else
    info "previous boot journal unavailable"
  fi

  # Only arm the shutdown verdict after a clean configuration check.
  if [[ $FAIL -eq 0 && -z "$first_boot" ]]; then
    printf '%s\n' "$current_boot" > "$STATE"
  fi

  section "SUMMARY"
  printf 'PASS=%d FAIL=%d WARN=%d\n' "$PASS" "$FAIL" "$WARN"

  if [[ $FAIL -ne 0 ]]; then
    printf 'RESULT: FAIL (%d failure(s), %d warning(s))\n' "$FAIL" "$WARN"
    info "Do not keep rebooting. Save this log and stop here."
    return 1
  fi

  if [[ $verdict -eq 1 ]]; then
    printf 'RESULT: PASS (the transition out of the fixed boot was clean)\n'
    return 0
  fi

  printf 'RESULT: CONFIG OK (shutdown verdict pending)\n'
  info "The reset reason above belongs to the reboot INTO this boot, which was"
  info "still the old configuration. That is expected."
  printf '\nNext steps:\n'
  printf '  1. Run the halt control test:  sudo systemctl halt\n'
  printf '  2. Power on, then run this script again.\n'
  printf '     It should report the halt transition as clean.\n'
  printf '  3. Run the S5 test:             sudo systemctl poweroff\n'
  printf '  4. Power on, then run this script again.\n'
  printf '     It should report the poweroff transition as clean.\n'
  printf '\nIf a transition reports 0x08000800 again, stop rebooting and keep the log.\n'
  return 0
}

if [[ $EUID -ne 0 ]]; then
  echo "ERROR: run with sudo so LnkCtl/ASPM state and dmesg are readable:" >&2
  echo "  sudo $0" >&2
  exit 2
fi

main "$@" 2>&1 | tee "$LOG"
exit "${PIPESTATUS[0]}"
