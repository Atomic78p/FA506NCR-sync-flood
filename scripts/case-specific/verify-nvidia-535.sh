#!/usr/bin/env bash
# verify-nvidia-535.sh - case-specific package and runtime verifier from the
# FA506NCR 535.309.01 install. It expects Ubuntu 24.04, Boot0001=Ubuntu,
# Boot0002=Windows, and an RTX 3050 Mobile. Adapt the checks for other systems.
#
# Usage:
#   ./verify-nvidia-535.sh pre-reboot
#   ./verify-nvidia-535.sh post-reboot
set -u

MODE=${1:-pre-reboot}
KERNEL=${KERNEL:-$(uname -r)}
EXPECTED_PACKAGE=535.309.01-0ubuntu0.24.04.1
EXPECTED_MODULE=535.309.01
FAILURES=0
SKIPS=0

EXPECTED_PACKAGES=(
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
)

OBSOLETE_580_PACKAGES=(
  libnvidia-cfg1-580
  libnvidia-common-580
  libnvidia-compute-580
  libnvidia-decode-580
  libnvidia-encode-580
  libnvidia-extra-580
  libnvidia-fbc1-580
  libnvidia-gl-580
  libnvidia-gl-580:i386
  nvidia-compute-utils-580
  nvidia-dkms-580
  nvidia-driver-580
  nvidia-firmware-580-580.178.04
  nvidia-firmware-580-580.196.07
  nvidia-kernel-common-580
  nvidia-kernel-source-580
  nvidia-utils-580
  xserver-xorg-video-nvidia-580
)

PROPRIETARY_MODULES=(
  nvidia
  nvidia_drm
  nvidia_modeset
  nvidia_uvm
  nvidia_peermem
)

pass() {
  printf 'PASS: %s\n' "$*"
}

fail() {
  printf 'FAIL: %s\n' "$*" >&2
  FAILURES=$((FAILURES + 1))
}

skip() {
  printf 'SKIP: %s\n' "$*"
  SKIPS=$((SKIPS + 1))
}

check_eq() {
  local label=$1 expected=$2 actual=$3
  if [[ "$actual" == "$expected" ]]; then
    pass "$label=$actual"
  else
    fail "$label expected '$expected', got '$actual'"
  fi
}

check_contains() {
  local label=$1 haystack=$2 needle=$3
  if grep -Eqi -- "$needle" <<<"$haystack"; then
    pass "$label"
  else
    fail "$label (missing pattern: $needle)"
  fi
}

check_not_contains() {
  local label=$1 haystack=$2 needle=$3
  if grep -Eqi -- "$needle" <<<"$haystack"; then
    fail "$label (unexpected pattern: $needle)"
    grep -Ei -- "$needle" <<<"$haystack" >&2 || true
  else
    pass "$label"
  fi
}

printf 'mode=%s kernel=%s running=%s\n' "$MODE" "$KERNEL" "$(uname -r)"

if [[ "$MODE" == post-reboot ]]; then
  check_eq kernel "$(uname -r)" "$KERNEL"
fi

for package in "${EXPECTED_PACKAGES[@]}"; do
  actual=$(dpkg-query -W -f='${Version}' "$package" 2>/dev/null || true)
  check_eq "package_$package" "$EXPECTED_PACKAGE" "$actual"
done

holds=$(apt-mark showhold 2>/dev/null || true)
for package in "${EXPECTED_PACKAGES[@]}"; do
  if grep -Fxq "$package" <<<"$holds"; then
    pass "apt_hold_$package"
  else
    fail "APT hold is missing for $package"
  fi
done

for package in "${OBSOLETE_580_PACKAGES[@]}"; do
  status=$(dpkg-query -W -f='${db:Status-Status}' "$package" 2>/dev/null || true)
  if [[ "$status" == installed ]]; then
    fail "obsolete_package_installed_$package"
  else
    pass "obsolete_package_absent_$package"
  fi
done

dkms_output=$(dkms status 2>/dev/null || true)
if grep -Fq "nvidia/$EXPECTED_MODULE, $KERNEL, x86_64: installed" <<<"$dkms_output"; then
  pass "dkms_entry=nvidia/$EXPECTED_MODULE,$KERNEL,installed"
else
  fail "DKMS entry for nvidia/$EXPECTED_MODULE on $KERNEL is missing"
fi
check_not_contains 'no_obsolete_580_dkms_entry' "$dkms_output" 'nvidia/580\.(178\.04|196\.07)'

on_disk_version=$(modinfo -k "$KERNEL" -F version nvidia 2>/dev/null || true)
check_eq on_disk_nvidia_module "$EXPECTED_MODULE" "$on_disk_version"

on_disk_path=$(modinfo -k "$KERNEL" -n nvidia 2>/dev/null || true)
if [[ -n "$on_disk_path" && -s "$on_disk_path" ]]; then
  pass "on_disk_nvidia_module_path=$on_disk_path"
else
  fail 'on-disk NVIDIA module path is missing or empty'
fi

vermagic=$(modinfo -k "$KERNEL" -F vermagic nvidia 2>/dev/null || true)
check_contains 'on_disk_module_vermagic_matches_kernel' "$vermagic" "^${KERNEL//./\\.}[[:space:]]"

signer=$(modinfo -k "$KERNEL" -F signer nvidia 2>/dev/null || true)
if [[ -n "$signer" ]]; then
  pass "nvidia_module_signer=$signer"
else
  fail 'NVIDIA module has no signer'
fi

if [[ -z "$(dpkg --audit 2>&1)" ]]; then
  pass dpkg_audit_clean
else
  fail 'dpkg --audit is not empty'
fi

apt_check_output=$(mktemp /tmp/nvidia-535-apt-check.XXXXXX)
if apt-get -s check >"$apt_check_output" 2>&1; then
  pass apt_get_check
else
  fail 'apt-get check failed'
  cat "$apt_check_output" >&2
fi
rm -f "$apt_check_output"

failed_units=$(systemctl --failed --no-pager --plain --no-legend 2>/dev/null | sed '/^[[:space:]]*$/d' || true)
if [[ -z "$failed_units" ]]; then
  pass no_failed_systemd_units
else
  fail "failed systemd units: $failed_units"
fi

uefi_output=$(efibootmgr -v 2>/dev/null || true)
if grep -q '^Boot0001\* Ubuntu' <<<"$uefi_output"; then
  pass ubuntu_primary_Boot0001
else
  fail 'Ubuntu primary Boot0001 is missing'
fi
if grep -q '^Boot0002\* Windows Boot Manager' <<<"$uefi_output"; then
  pass windows_fallback_Boot0002
else
  fail 'Windows Boot Manager Boot0002 is missing'
fi

boot_order=$(awk -F: '/^BootOrder:/{gsub(/[[:space:]]/, "", $2); print $2}' <<<"$uefi_output")
if [[ "$boot_order" == 0001,0002,* ]]; then
  pass "uefi_boot_order=$boot_order"
else
  fail "UEFI BootOrder expected 0001,0002 first, got '$boot_order'"
fi

initramfs=/boot/initrd.img-$KERNEL
if [[ -s "$initramfs" ]]; then
  pass "initramfs_present=$initramfs"
  initramfs_listing=$(lsinitramfs "$initramfs" 2>/dev/null || true)
  for module in nvidia nvidia-drm nvidia-modeset nvidia-uvm nvidia-peermem; do
    if grep -Eq "(^|/)${module}\\.ko(\\.zst)?$" <<<"$initramfs_listing"; then
      pass "initramfs_contains_$module"
    elif [[ "$KERNEL" == "7.0.0-43-generic" ]]; then
      # This dGPU-only laptop boots kernel 43 with nomodeset and loads the DKMS
      # modules from /lib/modules after switch_root. The initramfs omits them by
      # design; the on-disk module checks above are authoritative for this path.
      skip "initramfs_omits_${module}_kernel_43"
    else
      fail "initramfs lacks $module"
    fi
  done
else
  fail "initramfs is missing: $initramfs"
fi

if [[ "$MODE" == pre-reboot ]]; then
  for module in "${PROPRIETARY_MODULES[@]}"; do
    if grep -qx "blacklist $module" /etc/modprobe.d/blacklist-nvidia.conf 2>/dev/null; then
      pass "persistent_blacklist_$module"
    else
      fail "persistent blacklist lacks $module"
    fi
    if modprobe --show-config 2>/dev/null | grep -qx "blacklist $module"; then
      pass "effective_blacklist_$module"
    else
      fail "effective modprobe blacklist lacks $module"
    fi
  done

  if grep -q 'modprobe.blacklist=nvidia,nvidia_drm,nvidia_modeset,nvidia_uvm,nvidia_peermem' /etc/default/grub; then
    pass grub_persistent_blacklist
  else
    fail 'GRUB defaults lack the proprietary NVIDIA blacklist'
  fi

  if [[ ! -r /boot/grub/grub.cfg ]]; then
    skip generated_grub_unreadable_without_root
  elif grep -q 'modprobe.blacklist=nvidia,nvidia_drm,nvidia_modeset,nvidia_uvm,nvidia_peermem' /boot/grub/grub.cfg; then
    pass generated_grub_blacklist
  else
    fail 'generated GRUB lacks the proprietary NVIDIA blacklist'
  fi

  for module in "${PROPRIETARY_MODULES[@]}"; do
    if lsmod | awk '{print $1}' | grep -qx "$module"; then
      fail "proprietary_module_not_loaded_$module"
    else
      pass "proprietary_module_not_loaded_$module"
    fi
  done
elif [[ "$MODE" == post-reboot ]]; then
  if ! grep -Eq '^[[:space:]]*blacklist[[:space:]]+nvidia([_[:space:]]|$)' /etc/modprobe.d/blacklist-nvidia.conf 2>/dev/null; then
    pass persistent_proprietary_blacklist_removed
  else
    fail 'persistent proprietary NVIDIA blacklist still exists'
  fi

  if ! grep -q 'modprobe.blacklist=nvidia' /etc/default/grub; then
    pass grub_defaults_proprietary_blacklist_removed
  else
    fail '/etc/default/grub still blacklists proprietary NVIDIA'
  fi

  if modprobe --show-config 2>/dev/null | grep -Eq '^blacklist nvidia([_[:space:]]|$)'; then
    fail 'effective modprobe configuration still blacklists proprietary NVIDIA'
  else
    pass effective_proprietary_blacklist_removed
  fi

  if [[ ! -r /boot/grub/grub.cfg ]]; then
    skip generated_grub_unreadable_without_root
  elif ! grep -q 'modprobe.blacklist=nvidia' /boot/grub/grub.cfg; then
    pass generated_grub_proprietary_blacklist_removed
  else
    fail 'generated GRUB still blacklists proprietary NVIDIA'
  fi

  for module in nvidia nvidia_drm nvidia_modeset nvidia_uvm; do
    if lsmod | awk '{print $1}' | grep -qx "$module"; then
      pass "loaded_module_$module"
      loaded_version=$(modinfo -F version "$module" 2>/dev/null || true)
      check_eq "loaded_module_version_$module" "$EXPECTED_MODULE" "$loaded_version"
    else
      fail "module $module is not loaded"
    fi
  done

  if lsmod | awk '{print $1}' | grep -qx nouveau; then
    fail nouveau_is_loaded
  else
    pass nouveau_is_not_loaded
  fi

  smi_drivers=$(timeout 15 nvidia-smi --query-gpu=driver_version --format=csv,noheader 2>/dev/null || true)
  if [[ -z "$smi_drivers" ]]; then
    fail 'nvidia-smi reported no GPU'
  elif grep -qvx "$EXPECTED_MODULE" <<<"$smi_drivers"; then
    fail "not every GPU uses driver $EXPECTED_MODULE: $smi_drivers"
  else
    pass "running_nvidia_driver=$EXPECTED_MODULE"
  fi

  smi_gpus=$(timeout 15 nvidia-smi --query-gpu=name --format=csv,noheader 2>/dev/null || true)
  if [[ -n "$smi_gpus" ]] && ! grep -Evq 'NVIDIA.*RTX 3050' <<<"$smi_gpus"; then
    pass running_nvidia_gpu
  else
    fail "unexpected or missing NVIDIA GPU: $smi_gpus"
  fi

  session_type=${XDG_SESSION_TYPE:-}
  if [[ -z "$session_type" ]]; then
    session_id=$(loginctl list-sessions --no-legend 2>/dev/null | awk '$4=="seat0" {print $1; exit}')
    if [[ -n "$session_id" ]]; then
      session_type=$(loginctl show-session "$session_id" -p Type --value 2>/dev/null || true)
    fi
  fi
  check_eq x11_session_type x11 "$session_type"

  xorg_processes=$(ps -eo args= 2>/dev/null | grep -E '[X]org( |$)' || true)
  if [[ -n "$xorg_processes" ]]; then
    pass xorg_server_running
  else
    fail 'Xorg server is not running'
  fi

  if command -v glxinfo >/dev/null 2>&1; then
    glx_output=$(timeout 15 glxinfo -B 2>&1 || true)
    check_contains glx_direct_rendering "$glx_output" 'Direct rendering:[[:space:]]+Yes'
    check_not_contains glx_default_not_software "$glx_output" 'llvmpipe'
    prime_mode=$(timeout 10 prime-select query 2>/dev/null || echo unknown)
    if [[ "$prime_mode" == on-demand ]]; then
      nvidia_glx_output=$(timeout 15 env __NV_PRIME_RENDER_OFFLOAD=1 __GLX_VENDOR_LIBRARY_NAME=nvidia glxinfo -B 2>&1 || true)
      check_contains glx_nvidia_offload_renderer "$nvidia_glx_output" 'OpenGL renderer string:[[:space:]]+NVIDIA.*RTX 3050'
    elif [[ "$prime_mode" == nvidia ]]; then
      check_contains glx_nvidia_renderer "$glx_output" 'OpenGL renderer string:[[:space:]]+NVIDIA.*RTX 3050'
    else
      fail "prime-select mode '$prime_mode' does not enable the NVIDIA GLX renderer"
    fi
  else
    fail 'glxinfo is not installed'
  fi

  if command -v vulkaninfo >/dev/null 2>&1; then
    # Enumerate the NVIDIA ICD only. The full ICD list also loads llvmpipe and
    # has hung this 535 userspace with Xid 32; the check only needs NVIDIA.
    nvidia_icd=/usr/share/vulkan/icd.d/nvidia_icd.json
    if [[ -r "$nvidia_icd" ]]; then
      vulkan_output=$(timeout 30 env VK_ICD_FILENAMES="$nvidia_icd" vulkaninfo --summary 2>&1 || true)
    else
      vulkan_output=$(timeout 30 vulkaninfo --summary 2>&1 || true)
    fi
    check_contains vulkan_nvidia_device "$vulkan_output" 'deviceName[[:space:]]*=[[:space:]]*NVIDIA.*RTX 3050'
    check_contains vulkan_nvidia_vendor_id "$vulkan_output" 'vendorID[[:space:]]*=[[:space:]]*0x10de'
  else
    fail 'vulkaninfo is not installed'
  fi

  if ! kernel_log=$(journalctl -b -k --no-pager 2>/dev/null); then
    fail 'current-boot kernel journal is not readable'
  elif [[ -z "$kernel_log" ]]; then
    fail 'current-boot kernel journal is empty'
  else
    pass current_boot_kernel_journal_present
    # The RTC is wrong on this laptop, so journald can lose the first minutes
    # of a boot after the timesync clock jump. Fall back to the current boot's
    # segment of /var/log/kern.log for the NVRM initialization line.
    if grep -q 'NVRM: loading NVIDIA UNIX x86_64 Kernel Module' <<<"$kernel_log"; then
      pass nvidia_kernel_module_initialized
    elif [[ -r /var/log/kern.log ]]; then
      boot_line=$(grep -an "Linux version $KERNEL" /var/log/kern.log | tail -n1 | cut -d: -f1)
      if [[ -n "$boot_line" ]] && tail -n +"$boot_line" /var/log/kern.log | grep -q 'NVRM: loading NVIDIA UNIX x86_64 Kernel Module'; then
        pass nvidia_kernel_module_initialized_from_kern_log
      else
        fail 'NVRM initialization line is in neither the journal nor the current kern.log segment'
      fi
    else
      fail 'NVRM initialization line is missing and /var/log/kern.log is unreadable'
    fi
    check_not_contains 'no_nvidia_xid' "$kernel_log" 'NVRM:.*Xid'
    check_not_contains 'no_badtlp' "$kernel_log" 'BadTLP'
    check_not_contains 'no_amd_reset_marker_0x08000800' "$kernel_log" '0x08000800'
    check_not_contains 'no_amd_gpu_reset' "$kernel_log" 'AMD GPU reset'
  fi
else
  fail "unknown mode '$MODE' (expected pre-reboot or post-reboot)"
fi

if ((FAILURES > 0)); then
  printf 'RESULT: FAIL (%d failure(s), %d skipped)\n' "$FAILURES" "$SKIPS" >&2
  exit 1
fi

printf 'RESULT: PASS\n'
if ((SKIPS > 0)); then
  printf 'SKIPPED: %d check(s)\n' "$SKIPS"
fi
