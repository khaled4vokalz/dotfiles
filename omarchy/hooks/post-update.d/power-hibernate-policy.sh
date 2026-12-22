#!/usr/bin/env bash
# Ensure automatic suspend-then-hibernate and critical-battery hibernate drop-ins
# are installed on Omarchy laptops.
#
# Runs automatically:
#   1. At the end of `omarchy update` via ~/.config/omarchy/hooks/post-update.d/
#   2. During initial setup via dotfiles/link-configs.sh
#   3. Directly as root via `pkexec bash .../power-hibernate-policy.sh`

set -euo pipefail

# Only applies on Linux systems with systemd and hibernation swap configured (or Omarchy laptops).
if [[ ! -d /etc/systemd ]]; then
  exit 0
fi

if command -v omarchy-hw-laptop >/dev/null 2>&1 && ! omarchy-hw-laptop; then
  exit 0
fi

run_root() {
  if (( EUID == 0 )); then
    "$@"
  else
    sudo "$@"
  fi
}

SLEEP_CONF="/etc/systemd/sleep.conf.d/hibernate.conf"
LOGIND_CONF="/etc/systemd/logind.conf.d/30-hibernate.conf"
UPOWER_CONF="/etc/UPower/UPower.conf.d/99-hibernate.conf"

SLEEP_CONTENT='[Sleep]
# Transition from RAM sleep (s2idle) to disk hibernate after 60 minutes in sleep
# (60m idle -> sleep + 60m in sleep = 2 hours total inactivity).
HibernateDelaySec=60min
'

LOGIND_CONTENT='[Login]
# Use suspend-then-hibernate on laptop lid close (docked external monitor keeps HandleLidSwitchDocked=ignore).
HandleLidSwitch=suspend-then-hibernate
HandleLidSwitchExternalPower=suspend-then-hibernate
'

UPOWER_CONTENT='[UPower]
# Immediately hibernate to disk at 5% battery instead of CriticalPowerAction=Auto at 2%
# (which invokes suspend-then-hibernate and risks dying in RAM sleep before writing the image).
PercentageCritical=10.0
PercentageAction=5.0
CriticalPowerAction=Hibernate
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

logind_changed=0
upower_changed=0

if ! file_matches "$SLEEP_CONF" "$SLEEP_CONTENT"; then
  echo "[power-hibernate-policy] Installing $SLEEP_CONF..."
  install_dropin "$SLEEP_CONF" "$SLEEP_CONTENT"
fi

if ! file_matches "$LOGIND_CONF" "$LOGIND_CONTENT"; then
  echo "[power-hibernate-policy] Installing $LOGIND_CONF..."
  install_dropin "$LOGIND_CONF" "$LOGIND_CONTENT"
  logind_changed=1
fi

if [[ -d /etc/UPower ]] && ! file_matches "$UPOWER_CONF" "$UPOWER_CONTENT"; then
  echo "[power-hibernate-policy] Installing $UPOWER_CONF..."
  install_dropin "$UPOWER_CONF" "$UPOWER_CONTENT"
  upower_changed=1
fi

if (( logind_changed == 1 )); then
  echo "[power-hibernate-policy] Reloading systemd-logind configuration (SIGHUP)..."
  run_root systemctl reload systemd-logind.service || true
fi

if (( upower_changed == 1 )) && systemctl is-active --quiet upower.service 2>/dev/null; then
  echo "[power-hibernate-policy] Restarting upower.service..."
  run_root systemctl restart upower.service || true
fi
