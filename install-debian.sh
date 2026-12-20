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
      echo "Usage: ./install-debian.sh [OPTIONS]"
      echo ""
      echo "Options:"
      echo "  --skip-packages  Skip package installation (only link configs)"
      echo "  --skip-desktop   Skip desktop/GUI packages and configs"
      echo "                   (useful on headless servers, VMs, WSL, or pre-configured desktops)"
      echo "  --help, -h       Show this help message"
      exit 0
      ;;
  esac
done

echo "=========================================="
echo "  Debian/Ubuntu Installation Script"
echo "=========================================="
if [[ "$SKIP_PACKAGES" == true ]]; then
  echo "Mode: Skipping package installation"
fi
if [[ "$SKIP_DESKTOP" == true ]]; then
  echo "Mode: Skipping desktop environment"
fi

# Check if running on Debian-based system
if [[ ! -f /etc/debian_version ]]; then
  echo "Error: This script is for Debian/Ubuntu only"
  exit 1
fi

# Detect architecture
ARCH=$(uname -m)
case "$ARCH" in
  x86_64)
    ARCH_DEB="amd64"
    ARCH_RUST="x86_64-unknown-linux-gnu"
    ;;
  aarch64|arm64)
    ARCH_DEB="arm64"
    ARCH_RUST="aarch64-unknown-linux-gnu"
    ;;
  *)
    echo "Warning: Unsupported architecture: $ARCH"
    echo "Some tools may need to be installed manually"
    ARCH_DEB="amd64"
    ARCH_RUST="x86_64-unknown-linux-gnu"
    ;;
esac
echo "Architecture: $ARCH ($ARCH_DEB)"

# Create a temp directory for downloads and clean up on exit
TEMP_DIR=$(mktemp -d)
trap 'rm -rf "$TEMP_DIR"' EXIT

# Helper to query latest GitHub release tag (with fallback on rate limit)
github_latest_tag() {
  local repo="$1"
  local fallback="$2"
  local tag
  tag=$(curl -fsSL "https://api.github.com/repos/${repo}/releases/latest" 2>/dev/null | jq -r '.tag_name // empty' || true)
  if [[ -n "$tag" ]]; then
    echo "$tag"
  else
    echo "$fallback"
  fi
}

# Update system
update_system() {
  echo "Updating system..."
  sudo apt update && sudo apt upgrade -y
}

# Install base dependencies
install_dependencies() {
  echo "Installing base dependencies..."
  sudo apt install -y \
    curl \
    wget \
    gpg \
    jq \
    unzip \
    fontconfig \
    apt-transport-https \
    git \
    build-essential \
    ca-certificates
}

# Core CLI tools
install_cli_tools() {
  echo "Installing CLI tools..."
  local cli_pkgs=(
    zsh
    tree
    htop
    btop
    bat
    fd-find
    fzf
    ripgrep
  )

  if [[ "$SKIP_DESKTOP" == false ]]; then
    cli_pkgs+=(xclip wl-clipboard)
  fi

  sudo apt install -y "${cli_pkgs[@]}"

  mkdir -p "$HOME/.local/bin"
  export PATH="$HOME/.local/bin:$PATH"

  # bat / fd symlinks (installed as batcat / fdfind on Debian/Ubuntu)
  if command -v batcat &>/dev/null && ! command -v bat &>/dev/null; then
    ln -sf "$(command -v batcat)" "$HOME/.local/bin/bat"
  fi
  if command -v fdfind &>/dev/null && ! command -v fd &>/dev/null; then
    ln -sf "$(command -v fdfind)" "$HOME/.local/bin/fd"
  fi

  # lsd (available via apt on Debian 12+ / Ubuntu 23.04+, fallback to GitHub .deb)
  if ! command -v lsd &>/dev/null; then
    if apt-cache show lsd &>/dev/null; then
      sudo apt install -y lsd
    else
      local LSD_TAG LSD_VER
      LSD_TAG=$(github_latest_tag "lsd-rs/lsd" "v1.1.5")
      LSD_VER="${LSD_TAG#v}"
      curl -fsSLo "$TEMP_DIR/lsd.deb" "https://github.com/lsd-rs/lsd/releases/download/${LSD_TAG}/lsd_${LSD_VER}_${ARCH_DEB}.deb"
      sudo dpkg -i "$TEMP_DIR/lsd.deb"
    fi
  fi

  # zoxide
  if ! command -v zoxide &>/dev/null; then
    curl -sSfL https://raw.githubusercontent.com/ajeetdsouza/zoxide/main/install.sh | sh
  fi

  # yazi (file manager)
  if ! command -v yazi &>/dev/null; then
    echo "Installing yazi..."
    local YAZI_TAG
    YAZI_TAG=$(github_latest_tag "sxyazi/yazi" "v25.5.31")
    curl -fsSLo "$TEMP_DIR/yazi.zip" "https://github.com/sxyazi/yazi/releases/download/${YAZI_TAG}/yazi-${ARCH_RUST}.zip"
    unzip -o "$TEMP_DIR/yazi.zip" -d "$TEMP_DIR/yazi"
    sudo install "$TEMP_DIR/yazi/yazi-${ARCH_RUST}/yazi" /usr/local/bin/
    sudo install "$TEMP_DIR/yazi/yazi-${ARCH_RUST}/ya" /usr/local/bin/
  fi

  # starship
  if ! command -v starship &>/dev/null; then
    curl -sS https://starship.rs/install.sh | sh -s -- -y
  fi

  # GitHub CLI
  if ! command -v gh &>/dev/null; then
    sudo install -d -m 0755 /etc/apt/keyrings
    curl -fsSL https://cli.github.com/packages/githubcli-archive-keyring.gpg | sudo tee /etc/apt/keyrings/githubcli-archive-keyring.gpg >/dev/null
    sudo chmod go+r /etc/apt/keyrings/githubcli-archive-keyring.gpg
    echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/githubcli-archive-keyring.gpg] https://cli.github.com/packages stable main" | sudo tee /etc/apt/sources.list.d/github-cli.list >/dev/null
    sudo apt update
    sudo apt install -y gh
  fi

  # OpenCode AI CLI
  if ! command -v opencode &>/dev/null && [[ ! -x "$HOME/.opencode/bin/opencode" ]]; then
    echo "Installing OpenCode..."
    curl -fsSL https://opencode.ai/v2/install | bash -s -- --no-modify-path
  fi
}

# Install neovim (latest stable release)
install_neovim() {
  if command -v nvim &>/dev/null; then
    echo "Neovim already installed, skipping..."
    return
  fi
  echo "Installing Neovim..."
  local NVIM_TAG NVIM_ARCH
  NVIM_TAG=$(github_latest_tag "neovim/neovim" "v0.11.2")
  case "$ARCH" in
    x86_64) NVIM_ARCH="x86_64" ;;
    aarch64|arm64) NVIM_ARCH="arm64" ;;
    *) NVIM_ARCH="x86_64" ;;
  esac
  curl -fsSLo "$TEMP_DIR/nvim.tar.gz" "https://github.com/neovim/neovim/releases/download/${NVIM_TAG}/nvim-linux-${NVIM_ARCH}.tar.gz"
  tar -xzf "$TEMP_DIR/nvim.tar.gz" -C "$TEMP_DIR"
  sudo rm -rf /opt/nvim
  sudo mv "$TEMP_DIR/nvim-linux-${NVIM_ARCH}" /opt/nvim
  sudo ln -sf /opt/nvim/bin/nvim /usr/local/bin/nvim
}

# Install lazygit
install_lazygit() {
  if command -v lazygit &>/dev/null; then
    echo "lazygit already installed, skipping..."
    return
  fi
  echo "Installing lazygit..."
  local LAZYGIT_ARCH LAZYGIT_TAG LAZYGIT_VERSION
  case "$ARCH" in
    x86_64) LAZYGIT_ARCH="x86_64" ;;
    aarch64|arm64) LAZYGIT_ARCH="arm64" ;;
    *) LAZYGIT_ARCH="x86_64" ;;
  esac
  LAZYGIT_TAG=$(github_latest_tag "jesseduffield/lazygit" "v0.52.0")
  LAZYGIT_VERSION="${LAZYGIT_TAG#v}"
  curl -fsSLo "$TEMP_DIR/lazygit.tar.gz" "https://github.com/jesseduffield/lazygit/releases/download/${LAZYGIT_TAG}/lazygit_${LAZYGIT_VERSION}_Linux_${LAZYGIT_ARCH}.tar.gz"
  tar xf "$TEMP_DIR/lazygit.tar.gz" -C "$TEMP_DIR" lazygit
  sudo install "$TEMP_DIR/lazygit" -D -t /usr/local/bin/
}

# Install lazydocker
install_lazydocker() {
  if command -v lazydocker &>/dev/null; then
    echo "lazydocker already installed, skipping..."
    return
  fi
  echo "Installing lazydocker..."
  curl -fsSL https://raw.githubusercontent.com/jesseduffield/lazydocker/master/scripts/install_update_linux.sh | bash
}

# Install git-delta
install_delta() {
  if command -v delta &>/dev/null; then
    echo "git-delta already installed, skipping..."
    return
  fi
  echo "Installing git-delta..."
  if apt-cache show git-delta &>/dev/null; then
    sudo apt install -y git-delta
  else
    local DELTA_TAG DELTA_VER
    DELTA_TAG=$(github_latest_tag "dandavison/delta" "0.18.2")
    DELTA_VER="${DELTA_TAG#v}"
    curl -fsSLo "$TEMP_DIR/delta.deb" "https://github.com/dandavison/delta/releases/download/${DELTA_TAG}/git-delta_${DELTA_VER}_${ARCH_DEB}.deb"
    sudo dpkg -i "$TEMP_DIR/delta.deb"
  fi
}

# Install difftastic
install_difftastic() {
  if command -v difft &>/dev/null; then
    echo "difftastic already installed, skipping..."
    return
  fi
  echo "Installing difftastic..."
  local DIFFT_TAG
  DIFFT_TAG=$(github_latest_tag "Wilfred/difftastic" "0.64.0")
  curl -fsSLo "$TEMP_DIR/difft.tar.gz" "https://github.com/Wilfred/difftastic/releases/download/${DIFFT_TAG}/difft-${ARCH_RUST}.tar.gz"
  tar -xzf "$TEMP_DIR/difft.tar.gz" -C "$TEMP_DIR"
  sudo install "$TEMP_DIR/difft" /usr/local/bin/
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
    curl -fsSL https://mise.run | sh
    export PATH="$HOME/.local/bin:$PATH"
  fi

  # Go (latest stable tarball into /usr/local/go via $TEMP_DIR)
  if ! command -v go &>/dev/null; then
    echo "Installing Go..."
    local GO_TAG GO_ARCH
    GO_TAG=$(curl -fsSL "https://go.dev/VERSION?m=text" 2>/dev/null | head -n1 || echo "go1.24.4")
    [[ "$GO_TAG" == go* ]] || GO_TAG="go1.24.4"
    case "$ARCH" in
      x86_64) GO_ARCH="amd64" ;;
      aarch64|arm64) GO_ARCH="arm64" ;;
      *) GO_ARCH="amd64" ;;
    esac
    curl -fsSLo "$TEMP_DIR/go.tar.gz" "https://go.dev/dl/${GO_TAG}.linux-${GO_ARCH}.tar.gz"
    sudo rm -rf /usr/local/go
    sudo tar -C /usr/local -xzf "$TEMP_DIR/go.tar.gz"
  fi

  # tmux
  sudo apt install -y tmux
}

# Terminal emulators
install_terminals() {
  echo "Installing terminal emulators..."

  if ! command -v wezterm &>/dev/null; then
    sudo install -d -m 0755 /etc/apt/keyrings
    curl -fsSL https://apt.fury.io/wez/gpg.key | sudo gpg --yes --dearmor -o /etc/apt/keyrings/wezterm-fury.gpg
    sudo chmod 644 /etc/apt/keyrings/wezterm-fury.gpg
    echo 'deb [signed-by=/etc/apt/keyrings/wezterm-fury.gpg] https://apt.fury.io/wez/ * *' | sudo tee /etc/apt/sources.list.d/wezterm.list >/dev/null
    sudo apt update
    sudo apt install -y wezterm
  else
    echo "wezterm already installed"
  fi
}

# GUI Applications
install_gui_apps() {
  echo "Installing GUI applications..."

  # Brave Browser
  if ! command -v brave-browser &>/dev/null; then
    curl -fsS https://dl.brave.com/install.sh | sh
  else
    echo "Brave already installed"
  fi

  # VS Code
  if ! command -v code &>/dev/null; then
    sudo install -d -m 0755 /etc/apt/keyrings
    curl -fsSL https://packages.microsoft.com/keys/microsoft.asc | sudo gpg --yes --dearmor -o /etc/apt/keyrings/packages.microsoft.gpg
    sudo chmod 644 /etc/apt/keyrings/packages.microsoft.gpg
    echo "deb [arch=${ARCH_DEB} signed-by=/etc/apt/keyrings/packages.microsoft.gpg] https://packages.microsoft.com/repos/code stable main" | sudo tee /etc/apt/sources.list.d/vscode.list >/dev/null
    sudo apt update
    sudo apt install -y code
  else
    echo "VS Code already installed"
  fi

  # Zed editor (official self-updating tarball in ~/.local)
  if ! command -v zed &>/dev/null && ! command -v zeditor &>/dev/null && [[ ! -x "$HOME/.local/bin/zed" ]]; then
    echo "Installing Zed..."
    curl -f https://zed.dev/install.sh | sh
  else
    echo "Zed already installed"
  fi

  # Other useful GUI apps
  sudo apt install -y \
    thunar \
    imv \
    mpv \
    gnome-keyring
}

# Fonts
install_fonts() {
  echo "Installing fonts..."
  sudo apt install -y \
    fonts-jetbrains-mono \
    fonts-firacode \
    fonts-hack

  local FONT_DIR="$HOME/.local/share/fonts"
  mkdir -p "$FONT_DIR"

  # JetBrains Mono Nerd Font
  if [[ ! -f "$FONT_DIR/JetBrainsMonoNerdFont-Regular.ttf" ]]; then
    echo "Installing JetBrains Mono Nerd Font..."
    curl -fsSLo "$TEMP_DIR/JetBrainsMono.zip" "https://github.com/ryanoasis/nerd-fonts/releases/latest/download/JetBrainsMono.zip"
    unzip -o "$TEMP_DIR/JetBrainsMono.zip" -d "$FONT_DIR"
    fc-cache -fv
  fi
}

# Zsh setup
setup_zsh() {
  echo "Setting up Zsh..."

  local current_shell
  current_shell=$(getent passwd "$USER" | cut -d: -f7 || echo "${SHELL:-}")
  if [[ "$current_shell" != *"zsh"* ]]; then
    chsh -s "$(command -v zsh)"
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
    update_system
    install_dependencies
    install_dev_tools
    install_cli_tools
    install_neovim
    install_lazygit
    install_lazydocker
    install_delta
    install_difftastic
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
