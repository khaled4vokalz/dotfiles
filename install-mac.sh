#!/usr/bin/env bash

set -o errexit
set -o pipefail

DOTFILES_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Parse arguments
SKIP_PACKAGES=false
SKIP_DESKTOP=false
LINK_ARGS=()

for arg in "$@"; do
  case $arg in
    --skip-packages)
      SKIP_PACKAGES=true
      ;;
    --skip-desktop)
      SKIP_DESKTOP=true
      LINK_ARGS+=("--skip-desktop")
      ;;
    --help|-h)
      echo "Usage: ./install-mac.sh [OPTIONS]"
      echo ""
      echo "Options:"
      echo "  --skip-packages  Skip package installation (only link configs)"
      echo "  --skip-desktop   Skip GUI/desktop casks and fonts"
      echo "  --help, -h       Show this help message"
      exit 0
      ;;
  esac
done

echo "=========================================="
echo "  macOS Installation Script"
echo "=========================================="
if [[ "$SKIP_PACKAGES" == true ]]; then
  echo "Mode: Skipping package installation"
fi
if [[ "$SKIP_DESKTOP" == true ]]; then
  echo "Mode: Skipping desktop/GUI applications"
fi

# Check if running on macOS
if [[ "$(uname)" != "Darwin" ]]; then
  echo "Error: This script is for macOS only"
  exit 1
fi

# Create a temp directory for downloads and clean up on exit
TEMP_DIR=$(mktemp -d)
trap 'rm -rf "$TEMP_DIR"' EXIT

# Install Homebrew if not installed
install_homebrew() {
  if ! command -v brew &>/dev/null; then
    echo "Installing Homebrew..."
    /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"

    # Add brew to PATH for Apple Silicon / Intel
    if [[ -x /opt/homebrew/bin/brew ]]; then
      eval "$(/opt/homebrew/bin/brew shellenv)"
    elif [[ -x /usr/local/bin/brew ]]; then
      eval "$(/usr/local/bin/brew shellenv)"
    fi
  else
    echo "Homebrew already installed"
  fi
}

# Core CLI tools
install_cli_tools() {
  echo "Installing CLI tools..."
  brew install \
    git \
    curl \
    wget \
    zsh \
    bat \
    lsd \
    fd \
    fzf \
    ripgrep \
    zoxide \
    jq \
    tree \
    htop \
    btop \
    neovim \
    tmux \
    lazygit \
    lazydocker \
    yazi \
    starship \
    git-delta \
    difftastic \
    gh

  # OpenCode AI CLI
  if ! command -v opencode &>/dev/null && [[ ! -x "$HOME/.opencode/bin/opencode" ]]; then
    echo "Installing OpenCode..."
    curl -fsSL https://opencode.ai/v2/install | bash -s -- --no-modify-path
  fi
}

# Development tools
install_dev_tools() {
  echo "Installing development tools..."

  # Rust
  if ! command -v rustc &>/dev/null; then
    echo "Installing Rust..."
    curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y
    # shellcheck disable=SC1091
    source "$HOME/.cargo/env"
  else
    echo "Rust already installed"
  fi

  # mise (runtime manager replacing pyenv, nvm, etc.)
  if command -v mise &>/dev/null; then
    echo "mise already installed"
  else
    echo "Installing mise..."
    brew install mise
  fi

  # Go
  brew install go
}

# Terminal emulators
install_terminals() {
  echo "Installing terminal emulators..."
  brew install --cask wezterm
}

# GUI Applications
install_gui_apps() {
  echo "Installing GUI applications..."
  brew install --cask brave-browser
  brew install --cask visual-studio-code
  brew install --cask zed
  brew install --cask nikitabobko/tap/aerospace
}

# Fonts (now in core homebrew/cask)
install_fonts() {
  echo "Installing fonts..."
  brew install --cask font-jetbrains-mono-nerd-font
  brew install --cask font-fira-code-nerd-font
  brew install --cask font-hack-nerd-font
}

# Zsh setup
setup_zsh() {
  echo "Setting up Zsh..."

  # Check actual macOS login shell; prefer /bin/zsh or a zsh listed in /etc/shells
  local current_shell
  current_shell=$(dscl . -read "/Users/$USER" UserShell 2>/dev/null | awk '{print $2}' || echo "${SHELL:-}")
  if [[ "$current_shell" != *"zsh"* ]]; then
    local target_zsh
    target_zsh=$(command -v zsh)
    if ! grep -qxF "$target_zsh" /etc/shells 2>/dev/null; then
      target_zsh="/bin/zsh"
    fi
    chsh -s "$target_zsh"
  fi

  # Install Oh-My-Zsh
  if [[ ! -d "$HOME/.oh-my-zsh" ]]; then
    echo "Installing Oh-My-Zsh..."
    sh -c "$(curl -fsSL https://raw.githubusercontent.com/ohmyzsh/ohmyzsh/master/tools/install.sh)" "" --unattended
  else
    echo "Oh-My-Zsh already installed"
  fi

  # Install zsh plugins
  local ZSH_CUSTOM="${ZSH_CUSTOM:-$HOME/.oh-my-zsh/custom}"

  if [[ ! -d "$ZSH_CUSTOM/plugins/zsh-autosuggestions" ]]; then
    git clone https://github.com/zsh-users/zsh-autosuggestions "$ZSH_CUSTOM/plugins/zsh-autosuggestions"
  fi

  if [[ ! -d "$ZSH_CUSTOM/plugins/zsh-vi-mode" ]]; then
    git clone https://github.com/jeffreytse/zsh-vi-mode "$ZSH_CUSTOM/plugins/zsh-vi-mode"
  fi

  if [[ ! -d "$ZSH_CUSTOM/plugins/zsh-completions" ]]; then
    git clone https://github.com/zsh-users/zsh-completions "$ZSH_CUSTOM/plugins/zsh-completions"
  fi
}

# Tmux setup
setup_tmux() {
  echo "Setting up Tmux..."
  if [[ ! -d "$HOME/.tmux/plugins/tpm" ]]; then
    git clone https://github.com/tmux-plugins/tpm "$HOME/.tmux/plugins/tpm"
  fi
}

# Link configuration files
link_configs() {
  echo "Linking configuration files..."
  "$DOTFILES_DIR/link-configs.sh" "${LINK_ARGS[@]}"
}

main() {
  if [[ "$SKIP_PACKAGES" == false ]]; then
    install_homebrew
    install_cli_tools
    install_dev_tools
    if [[ "$SKIP_DESKTOP" == false ]]; then
      install_terminals
      install_gui_apps
      install_fonts
    fi
    setup_zsh
    setup_tmux
  fi

  link_configs

  echo ""
  echo "=========================================="
  echo "  Installation complete!"
  echo "=========================================="
  echo ""
  echo "Next steps:"
  echo "  1. Restart your terminal or run: source ~/.zshrc"
  echo "  2. Install tmux plugins: Press prefix + I in tmux"
  echo "  3. Open neovim to install plugins: nvim"
  echo ""
}

main "$@"
