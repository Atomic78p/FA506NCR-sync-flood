#!/usr/bin/env bash
# install-nvidia-535.sh - case-specific NVIDIA 535.309.01 transaction from the
# FA506NCR repair. It assumes:
#   - Ubuntu 24.04 with the verified 580.178.04 set installed and held
#   - the 16 verified 535.309.01 .deb files in $ROOT/nvidia-535.309.01-0ubuntu0.24.04.1-stage
#   - the verified 580.178.04 rollback archive in $ROOT/nvidia-rollback-580.178.04
#   - the proprietary NVIDIA blacklist active
# It is published as a record of what ran, not as a general installer.
# Read the script before running it. The caller owns the package state.
set -Eeuo pipefail

ROOT=${ROOT:-"$HOME/FA506NCR-diagnostics"}
STAGE="$ROOT/nvidia-535.309.01-0ubuntu0.24.04.1-stage"
ROLLBACK="$ROOT/nvidia-rollback-580.178.04"
VERIFY="$(dirname "$0")/verify-nvidia-535.sh"
[[ -x "$VERIFY" ]] || VERIFY="$ROOT/verify-nvidia-535.sh"
BUILD_LOG="$ROOT/nvidia-535.309.01-ubuntu-isolated-build.log"
KERNEL=${KERNEL:-$(uname -r)}
EXPECTED_PACKAGE=535.309.01-0ubuntu0.24.04.1
EXPECTED_MODULE=535.309.01
OLD_PACKAGE=580.178.04-0ubuntu0.24.04.1
STAMP=$(date +%Y%m%d-%H%M%S)
LOG="$ROOT/nvidia-535-install-$STAMP.log"
SIM_STATUS="${TMPDIR:-/tmp}/nvidia-535.309.01-install-simulation-status"
SIM_OUTPUT="${TMPDIR:-/tmp}/nvidia-535.309.01-install-simulation.txt"

LOCAL_PACKAGES=(
  libnvidia-cfg1-535_535.309.01-0ubuntu0.24.04.1_amd64.deb
  libnvidia-common-535_535.309.01-0ubuntu0.24.04.1_all.deb
  libnvidia-compute-535_535.309.01-0ubuntu0.24.04.1_amd64.deb
  libnvidia-decode-535_535.309.01-0ubuntu0.24.04.1_amd64.deb
  libnvidia-encode-535_535.309.01-0ubuntu0.24.04.1_amd64.deb
  libnvidia-extra-535_535.309.01-0ubuntu0.24.04.1_amd64.deb
  libnvidia-fbc1-535_535.309.01-0ubuntu0.24.04.1_amd64.deb
  libnvidia-gl-535_535.309.01-0ubuntu0.24.04.1_amd64.deb
  nvidia-compute-utils-535_535.309.01-0ubuntu0.24.04.1_amd64.deb
  nvidia-dkms-535_535.309.01-0ubuntu0.24.04.1_amd64.deb
  nvidia-driver-535_535.309.01-0ubuntu0.24.04.1_amd64.deb
  nvidia-firmware-535-535.309.01_535.309.01-0ubuntu0.24.04.1_amd64.deb
  nvidia-kernel-common-535_535.309.01-0ubuntu0.24.04.1_amd64.deb
  nvidia-kernel-source-535_535.309.01-0ubuntu0.24.04.1_amd64.deb
  nvidia-utils-535_535.309.01-0ubuntu0.24.04.1_amd64.deb
  xserver-xorg-video-nvidia-535_535.309.01-0ubuntu0.24.04.1_amd64.deb
)

EXPECTED_PACKAGE_NAMES=(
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

EXPECTED_REMOVALS=(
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
  nvidia-kernel-common-580
  nvidia-kernel-source-580
  nvidia-utils-580
  xserver-xorg-video-nvidia-580
)

ROLLBACK_PACKAGE_NAMES=(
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
  nvidia-kernel-common-580
  nvidia-kernel-source-580
  nvidia-utils-580
  xserver-xorg-video-nvidia-580
)

NVIDIA_580_HOLDS=(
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
  nvidia-kernel-common-580
  nvidia-kernel-source-580
  nvidia-utils-580
  xserver-xorg-video-nvidia-580
)

KERNEL_HOLDS=(
  linux-generic-hwe-24.04
  linux-headers-7.0.0-43-generic
  linux-headers-generic
  linux-image-7.0.0-43-generic
  linux-image-generic
  linux-modules-7.0.0-43-generic
)

TRANSACTION_STARTED=0
TRANSACTION_SUCCEEDED=0

mkdir -p "$(dirname "$LOG")" "${TMPDIR:-/tmp}"
exec > >(tee -a "$LOG") 2>&1

log() {
  printf '[%s] %s\n' "$(date --iso-8601=seconds)" "$*"
}

fail() {
  log "FAIL: $*"
  return 1
}

require_root() {
  [[ ${EUID} -eq 0 ]] || fail 'administrator authentication is required'
}

package_installed() {
  [[ "$(dpkg-query -W -f='${db:Status-Status}' "$1" 2>/dev/null || true)" == installed ]]
}

verify_blacklist() {
  local module effective_config
  effective_config=$(modprobe --show-config)
  for module in nvidia nvidia_drm nvidia_modeset nvidia_uvm nvidia_peermem; do
    grep -Fxq "blacklist $module" /etc/modprobe.d/blacklist-nvidia.conf \
      || { fail "persistent blacklist lacks $module"; return 1; }
    grep -Fxq "blacklist $module" <<<"$effective_config" \
      || { fail "effective modprobe blacklist lacks $module"; return 1; }
  done
  grep -q 'modprobe.blacklist=nvidia,nvidia_drm,nvidia_modeset,nvidia_uvm,nvidia_peermem' /etc/default/grub \
    || { fail 'GRUB defaults lack the proprietary NVIDIA blacklist'; return 1; }
  if [[ -r /boot/grub/grub.cfg ]]; then
    grep -q 'modprobe.blacklist=nvidia,nvidia_drm,nvidia_modeset,nvidia_uvm,nvidia_peermem' /boot/grub/grub.cfg \
      || { fail 'generated GRUB lacks the proprietary NVIDIA blacklist'; return 1; }
  elif [[ "${DRY_RUN:-0}" != 1 ]]; then
    fail 'generated GRUB configuration is not readable by the privileged transaction'
    return 1
  else
    log 'Generated GRUB is root-only in this environment; the privileged phase will verify it'
  fi
}

verify_input_hashes() {
  log 'Verifying all 16 local 535 package hashes and package metadata'
  (cd "$STAGE" && sha256sum -c SHA256SUMS)
  [[ "$(find "$STAGE" -maxdepth 1 -type f -name '*.deb' | wc -l)" -eq 16 ]] \
    || fail 'the local 535 stage does not contain exactly 16 .deb files'
  local filename package version
  for filename in "${LOCAL_PACKAGES[@]}"; do
    [[ -s "$STAGE/$filename" ]] || fail "missing local package file: $filename"
    package=$(dpkg-deb -f "$STAGE/$filename" Package)
    version=$(dpkg-deb -f "$STAGE/$filename" Version)
    [[ "$version" == "$EXPECTED_PACKAGE" ]] \
      || fail "$filename has unexpected version $version"
    printf '%s\n' "${EXPECTED_PACKAGE_NAMES[@]}" | grep -Fxq "$package" \
      || fail "$filename has unexpected package name $package"
  done

  log 'Verifying the checksum-protected 580.178.04 rollback archive'
  (cd "$ROLLBACK" && sha256sum -c SHA256SUMS)
}

verify_isolated_build() {
  log 'Requiring the successful isolated Ubuntu DKMS build evidence'
  [[ -s "$BUILD_LOG" ]] || fail "isolated build log is missing: $BUILD_LOG"
  grep -Fq "PASS: Ubuntu patched 535.309.01 DKMS source compiled in isolation for $KERNEL" "$BUILD_LOG" \
    || fail 'isolated Ubuntu DKMS build did not record a successful result'
  local module
  for module in nvidia nvidia-modeset nvidia-drm nvidia-uvm nvidia-peermem; do
    grep -Eq "^${module//-/\\-}\.ko[[:space:]]+version=$EXPECTED_MODULE" "$BUILD_LOG" \
      || fail "isolated build log lacks $module version $EXPECTED_MODULE"
  done
}

verify_preflight() {
  log 'Verifying current package, kernel, boot, and firmware state'
  [[ "$(uname -r)" == "$KERNEL" ]] || fail "running kernel is not $KERNEL"
  [[ -d "/lib/modules/$KERNEL/build" ]] || fail "kernel headers are missing for $KERNEL"
  [[ "$(dpkg-query -W -f='${Version}' nvidia-driver-580 2>/dev/null || true)" == "$OLD_PACKAGE" ]] \
    || fail 'the verified 580.178.04 package set is not installed'
  [[ -z "$(dpkg --audit 2>&1)" ]] || fail 'dpkg --audit is not clean'
  if [[ "${DRY_RUN:-0}" == 1 ]]; then
    apt-get -s check >/dev/null
  else
    apt-get check >/dev/null
  fi
  verify_blacklist
  efibootmgr -v | grep -q '^Boot0001\* Ubuntu' || fail 'Ubuntu Boot0001 is missing'
  efibootmgr -v | grep -q '^Boot0002\* Windows Boot Manager' || fail 'Windows Boot0002 is missing'
  local boot_order
  boot_order=$(efibootmgr -v | awk -F: '/^BootOrder:/{gsub(/[[:space:]]/, "", $2); print $2}')
  [[ "$boot_order" == 0001,0002,* ]] || fail "UEFI BootOrder is not 0001,0002 first: $boot_order"
  local package
  for package in "${EXPECTED_PACKAGE_NAMES[@]}"; do
    if package_installed "$package"; then
      fail "535 package is already installed; refusing an ambiguous transaction: $package"
    fi
  done
}

make_unheld_simulation_status() {
  python3 - "$SIM_STATUS" <<'PY'
from pathlib import Path
import sys

source = Path('/var/lib/dpkg/status').read_text()
target = Path(sys.argv[1])
package_names = {
    'libnvidia-cfg1-580',
    'libnvidia-common-580',
    'libnvidia-compute-580',
    'libnvidia-decode-580',
    'libnvidia-encode-580',
    'libnvidia-extra-580',
    'libnvidia-fbc1-580',
    'libnvidia-gl-580',
    'nvidia-compute-utils-580',
    'nvidia-dkms-580',
    'nvidia-driver-580',
    'nvidia-firmware-580-580.178.04',
    'nvidia-kernel-common-580',
    'nvidia-kernel-source-580',
    'nvidia-utils-580',
    'xserver-xorg-video-nvidia-580',
}
paragraphs = []
changed = set()
for paragraph in source.split('\n\n'):
    fields = {}
    for line in paragraph.splitlines():
        if line.startswith((' ', '\t')) or ':' not in line:
            continue
        key, value = line.split(':', 1)
        fields[key] = value.strip()
    identity = (fields.get('Package'), fields.get('Architecture'))
    if fields.get('Package') in package_names and fields.get('Status', '').startswith('hold '):
        paragraph = paragraph.replace('Status: hold ok installed', 'Status: install ok installed', 1)
        changed.add(identity)
    paragraphs.append(paragraph)
required = {
    ('nvidia-driver-580', 'amd64'),
    ('libnvidia-gl-580', 'amd64'),
    ('libnvidia-gl-580', 'i386'),
}
if not required <= changed:
    raise SystemExit(f'expected to unhold {required}, changed {changed}')
target.write_text('\n\n'.join(paragraphs))
print(f'unheld {len(changed)} NVIDIA 580 paragraphs in isolated simulation status')
PY
}

verify_exact_simulation() {
  log 'Simulating the exact NVIDIA-only APT transaction with isolated unheld state'
  make_unheld_simulation_status
  apt-get -s -y \
    -o Dir::State::status="$SIM_STATUS" \
    --allow-change-held-packages \
    --allow-downgrades \
    --no-install-recommends \
    install "$STAGE"/*.deb >"$SIM_OUTPUT"

  cat "$SIM_OUTPUT"
  grep -Eq '0 upgraded, 16 newly installed, 16 to remove' "$SIM_OUTPUT" \
    || fail 'APT simulation does not contain the expected 16 installs and 16 removals'
  grep -Eq '^Inst .*\(535\.309\.01-0ubuntu0\.24\.04\.1 ' "$SIM_OUTPUT" \
    || fail 'APT simulation does not install the selected package version'

  local actual_installs actual_removals expected_installs expected_removals
  actual_installs=$(awk '/^Inst /{print $2}' "$SIM_OUTPUT" | sort -u)
  expected_installs=$(printf '%s\n' "${EXPECTED_PACKAGE_NAMES[@]}" | sort -u)
  [[ "$actual_installs" == "$expected_installs" ]] \
    || fail 'APT simulation install set differs from the selected 16 packages'

  actual_removals=$(awk '/^Remv /{print $2}' "$SIM_OUTPUT" | sort -u)
  expected_removals=$(printf '%s\n' "${EXPECTED_REMOVALS[@]}" | sort -u)
  [[ "$actual_removals" == "$expected_removals" ]] \
    || fail 'APT simulation removal set differs from the 16 conflicting 580 packages'

  if grep -Eq '^Inst .*\(.*\) .*\[(i386|all)\]' "$SIM_OUTPUT"; then
    fail 'APT simulation unexpectedly installs a non-amd64 NVIDIA package'
  fi
  if grep -Eq '^Inst ' "$SIM_OUTPUT" | grep -Evq "\($EXPECTED_PACKAGE "; then
    fail 'APT simulation contains an unexpected install'
  fi
}

remove_surviving_580() {
  log 'Removing every remaining NVIDIA 580 package after the 535 install'
  local status package
  local surviving_580=()
  while read -r status package; do
    [[ "$status" == installed ]] || continue
    [[ "$package" == *-580* ]] || continue
    surviving_580+=("$package")
  done < <(dpkg-query -W -f='${db:Status-Status} ${Package}\n' 2>/dev/null)

  if ((${#surviving_580[@]} == 0)); then
    log 'No NVIDIA 580 package survived the 535 transaction'
    return 0
  fi

  for package in "${surviving_580[@]}"; do
    if [[ "$package" != nvidia-firmware-580-* ]]; then
      fail "unexpected surviving NVIDIA 580 package: $package"
      return 1
    fi
  done

  log "Removing surviving NVIDIA 580 firmware: ${surviving_580[*]}"
  if ! DEBIAN_FRONTEND=noninteractive apt-get remove -y \
    --allow-change-held-packages \
    "${surviving_580[@]}"; then
    fail 'could not remove surviving NVIDIA 580 firmware packages'
    return 1
  fi

  while read -r status package; do
    if [[ "$status" == installed && "$package" == *-580* ]]; then
      fail "NVIDIA 580 package remains installed: $package"
      return 1
    fi
  done < <(dpkg-query -W -f='${db:Status-Status} ${Package}\n' 2>/dev/null)
  log 'PASS: no NVIDIA 580 package remains installed'
}

restore_rollback() {
  log 'Restoring the checksum-verified NVIDIA 580.178.04 rollback set'
  dpkg --configure -a || true
  local installed_535=()
  local package
  for package in "${EXPECTED_PACKAGE_NAMES[@]}"; do
    if package_installed "$package"; then
      installed_535+=("$package")
    fi
  done
  if ((${#installed_535[@]} > 0)); then
    apt-mark unhold "${installed_535[@]}" >/dev/null 2>&1 || true
    if ! DEBIAN_FRONTEND=noninteractive apt-get remove -y \
      --allow-change-held-packages \
      "${installed_535[@]}"; then
      log 'CRITICAL: rollback could not remove the installed 535 packages'
      return 1
    fi
  fi
  if ! DEBIAN_FRONTEND=noninteractive apt-get install -y \
    --allow-change-held-packages \
    --allow-downgrades \
    --no-install-recommends \
    "$ROLLBACK"/*.deb; then
    log 'CRITICAL: rollback could not install the 580.178.04 package set'
    return 1
  fi
  apt-mark hold "${ROLLBACK_PACKAGE_NAMES[@]}" >/dev/null \
    || { log 'CRITICAL: rollback could not hold the restored 580 packages'; return 1; }

  if package_installed nvidia-firmware-580-580.196.07; then
    if ! DEBIAN_FRONTEND=noninteractive apt-get remove -y \
      --allow-change-held-packages \
      nvidia-firmware-580-580.196.07; then
      log 'CRITICAL: rollback could not remove the extra 580.196.07 firmware package'
      return 1
    fi
  fi

  local leftover_535=0
  for package in "${EXPECTED_PACKAGE_NAMES[@]}"; do
    if package_installed "$package"; then
      log "CRITICAL: rollback left 535 package installed: $package"
      leftover_535=1
    fi
  done
  ((leftover_535 == 0)) || return 1

  [[ "$(dpkg-query -W -f='${Version}' nvidia-driver-580 2>/dev/null || true)" == "$OLD_PACKAGE" ]] \
    || { fail 'rollback did not restore nvidia-driver-580'; return 1; }
  [[ "$(dpkg-query -W -f='${Version}' nvidia-dkms-580 2>/dev/null || true)" == "$OLD_PACKAGE" ]] \
    || { fail 'rollback did not restore nvidia-dkms-580'; return 1; }
  dkms status | grep -Fq "nvidia/580.178.04, $KERNEL, x86_64: installed" \
    || { fail 'rollback did not restore the 580.178.04 DKMS module'; return 1; }
  [[ "$(modinfo -k "$KERNEL" -F version nvidia 2>/dev/null || true)" == 580.178.04 ]] \
    || { fail 'rollback did not restore the on-disk 580.178.04 module'; return 1; }
  [[ -z "$(dpkg --audit 2>&1)" ]] \
    || { fail 'rollback left an incomplete dpkg transaction'; return 1; }
  apt-get check >/dev/null \
    || { fail 'rollback left APT dependencies broken'; return 1; }
  verify_blacklist || return 1
  efibootmgr -v | grep -q '^Boot0002\* Windows Boot Manager' \
    || { fail 'Windows Boot0002 is missing after rollback'; return 1; }
  log 'PASS: rollback restored and the proprietary NVIDIA blacklist remains active'
  return 0
}

on_exit() {
  local rc=$?
  trap - EXIT
  if ((rc != 0 && TRANSACTION_STARTED == 1 && TRANSACTION_SUCCEEDED == 0)); then
    log "Transaction failed with status $rc; automatic rollback is required"
    if ! restore_rollback; then
      log 'CRITICAL: automatic rollback failed; retain the blacklist and inspect the transaction log'
      rc=1
    fi
  fi
  exit "$rc"
}
trap on_exit EXIT

log "Starting NVIDIA 535 transaction validation; expected package $EXPECTED_PACKAGE"
verify_input_hashes
verify_isolated_build
verify_preflight
verify_exact_simulation

if [[ "${DRY_RUN:-0}" == 1 ]]; then
  log 'DRY RUN PASS: hashes, isolated build, preflight state, and exact APT transaction all validated'
  TRANSACTION_SUCCEEDED=1
  exit 0
fi

require_root
log 'Beginning the privileged NVIDIA-only package transaction'
apt-mark unhold "${NVIDIA_580_HOLDS[@]}" >/dev/null
TRANSACTION_STARTED=1

DEBIAN_FRONTEND=noninteractive apt-get install -y \
  --allow-change-held-packages \
  --allow-downgrades \
  --no-install-recommends \
  "$STAGE"/*.deb

remove_surviving_580

apt-mark hold "${EXPECTED_PACKAGE_NAMES[@]}" >/dev/null

log 'Running the pre-restart verification gate'
"$VERIFY" pre-reboot

TRANSACTION_SUCCEEDED=1
log 'PASS: NVIDIA 535.309.01 is installed, signed, held, and boot-safe while the proprietary blacklist remains active'
log 'No automatic restart was performed; inspect the gate output before changing the blacklist'
log "LOG=$LOG"
