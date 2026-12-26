#!/usr/bin/env bash

set -o errexit
set -o pipefail

DOTFILES_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONFIG_DIR="$HOME/.config"
BACKUP_DIR="$HOME/.dotfiles-backup-$(date +%Y%m%d-%H%M%S)"

# Auto-detect Omarchy so desktop configs are skipped by default there
SKIP_DESKTOP=false
if command -v omarchy &>/dev/null || [[ -d /usr/share/omarchy ]]; then
  SKIP_DESKTOP=true
fi

# Parse arguments
for arg in "$@"; do
  case $arg in
    --skip-desktop)
      SKIP_DESKTOP=true
      ;;
    --with-desktop)
      SKIP_DESKTOP=false
      ;;
    --help|-h)
      echo "Usage: ./link-configs.sh [OPTIONS]"
      echo ""
      echo "Options:"
      echo "  --skip-desktop  Skip linking desktop environment configs"
      echo "                  (waybar, wofi, fuzzel, wlogout, swaylock, hyprland)"
      echo "                  Auto-enabled when Omarchy is detected"
      echo "  --with-desktop  Force linking desktop environment configs"
      echo "  --help, -h      Show this help message"
      exit 0
      ;;
  esac
done

echo "=========================================="
echo "  Linking Configuration Files"
echo "=========================================="
echo "Dotfiles directory: $DOTFILES_DIR"
if [[ "$SKIP_DESKTOP" == true ]]; then
  echo "Mode: Skipping desktop environment configs"
fi
echo ""

# Create a backup of existing config if it exists and is not a symlink
backup_if_exists() {
  local target="$1"
  if [[ -e "$target" && ! -L "$target" ]]; then
    mkdir -p "$BACKUP_DIR"
    echo "  Backing up existing: $target -> $BACKUP_DIR/"
    mv "$target" "$BACKUP_DIR/"
  elif [[ -L "$target" ]]; then
    rm -f "$target"
  fi
}

# Create symlink
create_link() {
  local source="$1"
  local target="$2"

  if [[ ! -e "$source" ]]; then
    echo "  Skipping (source not found): $source"
    return
  fi

  backup_if_exists "$target"

  # Create parent directory if needed
  mkdir -p "$(dirname "$target")"

  ln -sf "$source" "$target"
  echo "  Linked: $target -> $source"
}

# Detect OS
detect_os() {
  case "$(uname -s)" in
    Darwin) echo "macos" ;;
    Linux) echo "linux" ;;
    *) echo "unknown" ;;
  esac
}

OS=$(detect_os)
echo "Detected OS: $OS"
echo ""

# ============================================
# Common configurations (all platforms)
# ============================================
echo "Linking common configurations..."

# Shell configs
create_link "$DOTFILES_DIR/.zshrc" "$HOME/.zshrc"
create_link "$DOTFILES_DIR/.bashrc" "$HOME/.bashrc"
create_link "$DOTFILES_DIR/.vimrc" "$HOME/.vimrc"

# Starship prompt
create_link "$DOTFILES_DIR/starship.toml" "$CONFIG_DIR/starship.toml"

# Neovim
create_link "$DOTFILES_DIR/nvim" "$CONFIG_DIR/nvim"

# Wezterm
create_link "$DOTFILES_DIR/wezterm" "$CONFIG_DIR/wezterm"

# Rex (key bindings mirror wezterm/03-keys.lua)
create_link "$DOTFILES_DIR/rex" "$CONFIG_DIR/rex"

# Alacritty
create_link "$DOTFILES_DIR/alacritty" "$CONFIG_DIR/alacritty"

# Tmux
create_link "$DOTFILES_DIR/tmux/tmux.conf" "$HOME/.tmux.conf"
create_link "$DOTFILES_DIR/tmux/tmux.reset.conf" "$HOME/.tmux.reset.conf"

# Lazygit
create_link "$DOTFILES_DIR/lazygit" "$CONFIG_DIR/lazygit"

# Yazi
create_link "$DOTFILES_DIR/yazi" "$CONFIG_DIR/yazi"

# Git delta themes
create_link "$DOTFILES_DIR/delta" "$CONFIG_DIR/delta"

# Wallpapers
create_link "$DOTFILES_DIR/wallpapers" "$CONFIG_DIR/wallpapers"

# ============================================
# macOS-specific configurations
# ============================================
if [[ "$OS" == "macos" ]]; then
  echo ""
  echo "Linking macOS-specific configurations..."

  # Aerospace (macOS tiling window manager)
  if [[ -d "$DOTFILES_DIR/aerospace" ]]; then
    create_link "$DOTFILES_DIR/aerospace" "$CONFIG_DIR/aerospace"
  fi
fi

# ============================================
# Linux-specific configurations
# ============================================
if [[ "$OS" == "linux" ]]; then
  echo ""
  echo "Linking Linux-specific configurations..."

  # Always link hypr_khaled (it's your custom overrides, won't break anything)
  create_link "$DOTFILES_DIR/hypr_khaled" "$CONFIG_DIR/hypr_khaled"

  # Link custom Omarchy shell plugins, menu extensions, and automation hooks when Omarchy is installed
  if [[ -d "$CONFIG_DIR/omarchy" ]]; then
    for plugin_name in khaled.workspaces khaled.idle-sleep; do
      if [[ -d "$DOTFILES_DIR/omarchy/plugins/$plugin_name" ]]; then
        create_link "$DOTFILES_DIR/omarchy/plugins/$plugin_name" "$CONFIG_DIR/omarchy/plugins/$plugin_name"
      fi
    done

    if [[ -f "$DOTFILES_DIR/omarchy/extensions/omarchy-menu.jsonc" ]]; then
      create_link \
        "$DOTFILES_DIR/omarchy/extensions/omarchy-menu.jsonc" \
        "$CONFIG_DIR/omarchy/extensions/omarchy-menu.jsonc"
    fi

    if [[ -f "$CONFIG_DIR/omarchy/shell.json" ]] && command -v jq &>/dev/null; then
      tmp_shell="$(mktemp)"
      if jq '.idle.screensaver = 300 | .idle.lock = 600' "$CONFIG_DIR/omarchy/shell.json" >"$tmp_shell"; then
        mv "$tmp_shell" "$CONFIG_DIR/omarchy/shell.json"
      else
        rm -f "$tmp_shell"
      fi
    fi

    if command -v omarchy-shell &>/dev/null && command -v omarchy &>/dev/null; then
      omarchy-shell -q shell rescanPlugins >/dev/null 2>&1 || true
      omarchy plugin enable khaled.workspaces >/dev/null 2>&1 || true
      omarchy plugin enable khaled.idle-sleep >/dev/null 2>&1 || true
    fi

    for hook_name in nvidia-hibernate-fix.sh power-hibernate-policy.sh bluetooth-stability.sh; do
      if [[ -f "$DOTFILES_DIR/omarchy/hooks/post-update.d/$hook_name" ]]; then
        create_link \
          "$DOTFILES_DIR/omarchy/hooks/post-update.d/$hook_name" \
          "$CONFIG_DIR/omarchy/hooks/post-update.d/$hook_name"
        # Run once on setup (fast unprivileged no-op if already applied; prompts sudo on fresh install)
        bash "$DOTFILES_DIR/omarchy/hooks/post-update.d/$hook_name"
      fi
    done
  fi

  # XDG terminals list and WezTerm desktop override (--always-new-process avoids Wayland wl_surface crash on fractional scale)
  create_link "$DOTFILES_DIR/xdg-terminals.list" "$CONFIG_DIR/xdg-terminals.list"
  if [[ -f "$DOTFILES_DIR/wezterm/org.wezfurlong.wezterm.desktop" ]]; then
    create_link \
      "$DOTFILES_DIR/wezterm/org.wezfurlong.wezterm.desktop" \
      "$HOME/.local/share/applications/org.wezfurlong.wezterm.desktop"
  fi

  # WirePlumber Bluetooth headset call-mode settings (mSBC toggle, headset mic autoswitch)
  if [[ -f "$DOTFILES_DIR/wireplumber/wireplumber.conf.d/51-bluetooth-headset-stability.conf" ]]; then
    create_link \
      "$DOTFILES_DIR/wireplumber/wireplumber.conf.d/51-bluetooth-headset-stability.conf" \
      "$CONFIG_DIR/wireplumber/wireplumber.conf.d/51-bluetooth-headset-stability.conf"
  fi

  # Noise-reduced laptop mic: fallback input, and keeps Bluetooth headsets in A2DP when chosen for calls
  if [[ -f "$DOTFILES_DIR/pipewire/filter-chain.conf.d/60-laptop-mic-noise-reduction.conf" ]]; then
    create_link \
      "$DOTFILES_DIR/pipewire/filter-chain.conf.d/60-laptop-mic-noise-reduction.conf" \
      "$CONFIG_DIR/pipewire/filter-chain.conf.d/60-laptop-mic-noise-reduction.conf"
    if command -v systemctl >/dev/null 2>&1; then
      systemctl --user enable --now filter-chain.service || true
    fi
  fi

  # Desktop environment configs (skip if using Omarchy or similar)
  if [[ "$SKIP_DESKTOP" == false ]]; then
    # Note: Main hyprland config should source hypr_khaled/custom.conf
    # Create a minimal hyprland config if it doesn't exist
    if [[ ! -e "$CONFIG_DIR/hypr/hyprland.conf" ]]; then
      mkdir -p "$CONFIG_DIR/hypr"
      cat > "$CONFIG_DIR/hypr/hyprland.conf" << 'EOF'
# Hyprland configuration
# This sources the custom config from dotfiles
source = ~/.config/hypr_khaled/custom.conf

# Add your machine-specific configs below
EOF
      echo "  Created: $CONFIG_DIR/hypr/hyprland.conf"
    fi

    # Waybar
    create_link "$DOTFILES_DIR/waybar" "$CONFIG_DIR/waybar"

    # Wofi
    create_link "$DOTFILES_DIR/wofi" "$CONFIG_DIR/wofi"

    # Fuzzel
    create_link "$DOTFILES_DIR/fuzzel" "$CONFIG_DIR/fuzzel"

    # Wlogout
    create_link "$DOTFILES_DIR/wlogout" "$CONFIG_DIR/wlogout"

    # Swaylock
    create_link "$DOTFILES_DIR/swaylock" "$CONFIG_DIR/swaylock"
  else
    echo "  Skipped desktop configs (waybar, wofi, fuzzel, wlogout, swaylock)"

    # Auto-add require/source line to existing Hyprland config (Omarchy Lua or legacy .conf)
    HYPR_LUA="$CONFIG_DIR/hypr/hyprland.lua"
    HYPR_CONF="$CONFIG_DIR/hypr/hyprland.conf"
    SOURCE_LINE="source = ~/.config/hypr_khaled/custom.conf"

    if [[ -f "$HYPR_LUA" ]]; then
      if grep -qF 'hypr_khaled.custom' "$HYPR_LUA"; then
        echo "  hypr_khaled.custom already required in hyprland.lua"
      else
        echo "" >> "$HYPR_LUA"
        echo "-- Custom overrides from dotfiles" >> "$HYPR_LUA"
        echo 'require("hypr_khaled.custom")' >> "$HYPR_LUA"
        echo "  Added require(\"hypr_khaled.custom\") to: $HYPR_LUA"
      fi
    elif [[ -f "$HYPR_CONF" ]]; then
      if grep -qF "hypr_khaled/custom.conf" "$HYPR_CONF"; then
        echo "  hypr_khaled already sourced in hyprland.conf"
      else
        echo "" >> "$HYPR_CONF"
        echo "# Custom overrides from dotfiles" >> "$HYPR_CONF"
        echo "$SOURCE_LINE" >> "$HYPR_CONF"
        echo "  Added source line to: $HYPR_CONF"
      fi
    else
      echo "  No hyprland.lua or hyprland.conf found - skipping source injection"
    fi
  fi
fi

# ============================================
# Git configuration
# ============================================
echo ""
echo "Setting up Git configuration..."

# Configure git delta as pager
if command -v delta &>/dev/null; then
  git config --global core.pager "delta"
  git config --global interactive.diffFilter "delta --color-only"
  git config --global delta.navigate true
  git config --global merge.conflictStyle zdiff3
  git config --global delta.line-numbers true
  git config --global delta.side-by-side false

  # Include delta themes
  if [[ -f "$CONFIG_DIR/delta/themes.gitconfig" ]]; then
    git config --global include.path "$CONFIG_DIR/delta/themes.gitconfig"
  fi

  echo "  Configured git to use delta"
fi

# Configure difftastic if available
if command -v difft &>/dev/null; then
  git config --global diff.external difft
  echo "  Configured git to use difftastic"
fi

echo ""
echo "=========================================="
echo "  Configuration linking complete!"
echo "=========================================="

if [[ -d "$BACKUP_DIR" ]]; then
  echo ""
  echo "Backups of existing configs saved to:"
  echo "  $BACKUP_DIR"
fi
