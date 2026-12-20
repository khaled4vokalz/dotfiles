#!/usr/bin/env bash
# Ensure hibernation resume works on hybrid iGPU + NVIDIA Omarchy laptops until
# upstream Omarchy merges the hybrid initramfs fix (omacom/omarchy#8352 / #8263 / #14410).
#
# Runs automatically:
#   1. At the end of `omarchy update` via ~/.config/omarchy/hooks/post-update.d/
#      (inside omarchy update's active sudo session).
#   2. During initial setup via dotfiles/link-configs.sh on a fresh Omarchy install.
#
# Once upstream Omarchy stops putting nvidia* in MODULES for hybrid laptops,
# the effective MODULES check below sees no nvidia modules and becomes a fast no-op.

set -euo pipefail

# Only applies to Omarchy machines with hybrid graphics (NVIDIA present, but an iGPU drives the display).
if ! command -v omarchy-hw-nvidia >/dev/null 2>&1 || ! command -v omarchy-hw-nvidia-display >/dev/null 2>&1; then
  exit 0
fi

if ! omarchy-hw-nvidia || omarchy-hw-nvidia-display; then
  exit 0
fi

# Only applies when Limine UKI builder is installed.
if ! command -v limine-mkinitcpio >/dev/null 2>&1; then
  exit 0
fi

MKINITCPIO_NVIDIA_CONF="/etc/mkinitcpio.conf.d/nvidia.conf"
MODULES_LOAD_NVIDIA_CONF="/etc/modules-load.d/nvidia.conf"
UKI_PATH="/boot/EFI/Linux/omarchy_linux-omarchy.efi"

needs_rebuild=0

# Evaluate effective mkinitcpio MODULES across /etc/mkinitcpio.conf and all drop-ins in sorted order.
# If upstream later strips nvidia* in a later drop-in (PR #14410) or omits nvidia.conf (PR #8263),
# effective_modules will not contain nvidia and we leave /etc/mkinitcpio.conf.d/ untouched.
effective_modules=$(
  bash -c '
    MODULES=()
    [[ -r /etc/mkinitcpio.conf ]] && source /etc/mkinitcpio.conf
    for conf in /etc/mkinitcpio.conf.d/*.conf; do
      [[ -r $conf ]] && source "$conf"
    done
    printf " %s " "${MODULES[*]:-}"
  ' 2>/dev/null || true
)

if [[ $effective_modules == *" nvidia "* || $effective_modules == *" nvidia_drm "* ]]; then
  if [[ -f $MKINITCPIO_NVIDIA_CONF ]] && grep -Eq '^[[:space:]]*MODULES\+?=\(.*nvidia' "$MKINITCPIO_NVIDIA_CONF"; then
    echo "[nvidia-hibernate-fix] Disabling early initramfs NVIDIA loading in $MKINITCPIO_NVIDIA_CONF..."
    sudo install -d -m 0755 /var/backups
    sudo cp -a "$MKINITCPIO_NVIDIA_CONF" /var/backups/nvidia.mkinitcpio.bak
    sudo tee "$MKINITCPIO_NVIDIA_CONF" >/dev/null <<'EOF'
# Do not early-load NVIDIA modules in the initramfs on this hybrid Intel+NVIDIA laptop.
# Intel i915 drives the display for early KMS / Plymouth LUKS unlock, while loading
# nvidia in the initramfs causes nv_pmops_freeze (-5) to abort hibernation resume
# when NVreg_PreserveVideoMemoryAllocations=1 is set.
#MODULES+=(nvidia nvidia_modeset nvidia_uvm nvidia_drm)
EOF
    needs_rebuild=1
  fi
fi

# Ensure NVIDIA modules still load deterministically after switch_root on cold boots
# (unless already configured in /etc/modules-load.d or /usr/lib/modules-load.d by upstream).
if ! grep -Ehv '^[[:space:]]*(#|$)' /etc/modules-load.d/*.conf /usr/lib/modules-load.d/*.conf 2>/dev/null | grep -qx 'nvidia_drm'; then
  echo "[nvidia-hibernate-fix] Installing $MODULES_LOAD_NVIDIA_CONF for post-switch_root NVIDIA loading..."
  sudo install -d -m 0755 /etc/modules-load.d
  sudo tee "$MODULES_LOAD_NVIDIA_CONF" >/dev/null <<'EOF'
# Load NVIDIA modules after switch_root (after initramfs hibernation resume completes)
nvidia
nvidia_modeset
nvidia_uvm
nvidia_drm
EOF
fi

# Also rebuild if the active UKI image still has nvidia.ko bundled inside it.
if (( needs_rebuild == 0 )) && [[ -r $UKI_PATH ]] && command -v lsinitcpio >/dev/null 2>&1; then
  if [[ $effective_modules != *" nvidia "* && $effective_modules != *" nvidia_drm "* ]] &&
    lsinitcpio "$UKI_PATH" 2>/dev/null | grep -q '/nvidia\.ko'; then
    echo "[nvidia-hibernate-fix] $UKI_PATH still contains nvidia.ko; scheduling UKI rebuild..."
    needs_rebuild=1
  fi
fi

if (( needs_rebuild == 1 )); then
  echo "[nvidia-hibernate-fix] Rebuilding Limine UKI boot images..."
  log_file=$(mktemp)
  trap 'rm -f "$log_file"' EXIT
  sudo limine-mkinitcpio 2>&1 | tee "$log_file"
  if grep -q 'mkinitcpio failed for kernel' "$log_file"; then
    echo "[nvidia-hibernate-fix] ERROR: limine-mkinitcpio reported a kernel build failure" >&2
    exit 1
  fi
  echo "[nvidia-hibernate-fix] Hibernation resume fix applied successfully."
fi
