#!/usr/bin/env bash
# Disable USB autosuspend for Bluetooth USB controllers (btusb) so active A2DP/BLE
# audio links (e.g. Jabra headphones on Intel AX211 btusb) do not drop mid-session.
#
# Runs automatically:
#   1. At the end of `omarchy update` via ~/.config/omarchy/hooks/post-update.d/
#   2. During initial setup via dotfiles/link-configs.sh
#   3. Directly as root via `pkexec bash .../bluetooth-stability.sh`

set -euo pipefail

if [[ ! -d /etc/modprobe.d ]] || [[ ! -d /sys/class/bluetooth && ! -d /sys/module/btusb ]]; then
  exit 0
fi

run_root() {
  if (( EUID == 0 )); then
    "$@"
  else
    sudo "$@"
  fi
}

MODPROBE_CONF="/etc/modprobe.d/btusb-autosuspend.conf"
UDEV_RULE="/etc/udev/rules.d/50-btusb-autosuspend.rules"

MODPROBE_CONTENT='# Prevent USB Bluetooth controllers (btusb) from entering USB autosuspend,
# which causes periodic A2DP/headset disconnects on Intel AX201/AX211 and USB BT adapters.
options btusb enable_autosuspend=0
'

UDEV_CONTENT='# Keep USB Bluetooth controllers awake across hotplug and resume even if a power daemon toggles USB autosuspend.
ACTION=="add|change", SUBSYSTEM=="usb", ATTR{bDeviceClass}=="e0", ATTR{bDeviceSubClass}=="01", ATTR{bDeviceProtocol}=="01", TEST=="power/control", ATTR{power/control}="on"
ACTION=="add|bind|change", SUBSYSTEM=="usb", DRIVER=="btusb", TEST=="../power/control", ATTR{../power/control}="on"
'

file_matches() {
  local target="$1"
  local expected="$2"
  [[ -r "$target" ]] || return 1
  local current
  current="$(cat "$target"; printf x)"
  current="${current%x}"
  [[ "$current" == "$expected" ]]
}

install_dropin() {
  local target="$1"
  local content="$2"
  local tmp
  tmp="$(mktemp)"
  printf '%s' "$content" >"$tmp"
  run_root install -d -m 0755 "$(dirname "$target")"
  run_root install -m 0644 -o root -g root "$tmp" "$target"
  rm -f "$tmp"
}

udev_changed=0

if ! file_matches "$MODPROBE_CONF" "$MODPROBE_CONTENT"; then
  echo "[bluetooth-stability] Installing $MODPROBE_CONF..."
  install_dropin "$MODPROBE_CONF" "$MODPROBE_CONTENT"
fi

if [[ -d /etc/udev ]] && ! file_matches "$UDEV_RULE" "$UDEV_CONTENT"; then
  echo "[bluetooth-stability] Installing $UDEV_RULE..."
  install_dropin "$UDEV_RULE" "$UDEV_CONTENT"
  udev_changed=1
fi

if (( udev_changed == 1 )) && command -v udevadm >/dev/null 2>&1; then
  echo "[bluetooth-stability] Reloading udev rules..."
  run_root udevadm control --reload || true
fi

# Apply immediately to any active HCI USB controllers without requiring a reboot.
shopt -s nullglob
for ctrl in /sys/class/bluetooth/hci*/device/../power/control; do
  if [[ -r "$ctrl" ]] && [[ "$(cat "$ctrl")" != "on" ]]; then
    echo "[bluetooth-stability] Disabling live USB autosuspend on $ctrl..."
    printf 'on\n' | run_root tee "$ctrl" >/dev/null
  fi
done
