#!/usr/bin/env bash
set -euo pipefail

SUDO=""
PKG_MANAGER=""
PKG_UPDATE_CMD=()
PKG_INSTALL_CMD=()

log() {
  printf '==> %s\n' "$*"
}

warn() {
  printf 'WARNING: %s\n' "$*" >&2
}

err() {
  printf 'ERROR: %s\n' "$*" >&2
}

require_wsl() {
  if [[ ! -r /proc/version ]] || ! grep -qi microsoft /proc/version; then
    err "This script is intended to run inside WSL."
    exit 1
  fi
}

require_root_tools() {
  if command -v sudo >/dev/null 2>&1; then
    SUDO="sudo"
  else
    if [[ $EUID -ne 0 ]]; then
      err "Run as root or install sudo."
      exit 1
    fi
    SUDO=""
  fi
}

detect_package_manager() {
  if [[ ! -f /etc/os-release ]]; then
    err "/etc/os-release not found; cannot determine distribution."
    exit 1
  fi

  # shellcheck disable=SC1091
  source /etc/os-release

  local candidates=("$ID")
  if [[ -n "${ID_LIKE:-}" ]]; then
    # shellcheck disable=SC2206 # intentional word splitting on ID_LIKE
    candidates+=($ID_LIKE)
  fi

  for candidate in "${candidates[@]}"; do
    case "$candidate" in
      arch|manjaro)
        PKG_MANAGER="pacman"
        PKG_UPDATE_CMD=("$SUDO" "pacman" "-Sy")
        PKG_INSTALL_CMD=("$SUDO" "pacman" "-S" "--noconfirm" "--needed")
        return
        ;;
      ubuntu|debian)
        PKG_MANAGER="apt"
        PKG_UPDATE_CMD=("$SUDO" "apt-get" "update")
        PKG_INSTALL_CMD=("$SUDO" "apt-get" "install" "-y")
        return
        ;;
      fedora|rhel|centos)
        PKG_MANAGER="dnf"
        PKG_UPDATE_CMD=("$SUDO" "dnf" "-y" "makecache")
        PKG_INSTALL_CMD=("$SUDO" "dnf" "-y" "install")
        return
        ;;
      opensuse*|sles)
        PKG_MANAGER="zypper"
        PKG_UPDATE_CMD=("$SUDO" "zypper" "--gpg-auto-import-keys" "refresh")
        PKG_INSTALL_CMD=("$SUDO" "zypper" "--non-interactive" "install" "--no-recommends")
        return
        ;;
    esac
  done

  err "Unsupported or unknown distribution ($ID)."
  exit 1
}

map_package_name() {
  local tool=$1
  case "${PKG_MANAGER}:${tool}" in
    apt:python)
      printf '%s' "python3"
      ;;
    apt:antigen)
      printf '%s' "zsh-antigen"
      ;;
    apt:bat)
      printf '%s' "bat"
      ;;
    apt:zoxide)
      printf '%s' "zoxide"
      ;;
    apt:sops)
      printf '%s' ""
      ;;
    apt:awscli|apt:kubectl|apt:k9s|apt:lazygit|apt:kubecolor|apt:vivid|apt:eza|apt:starship)
      printf '%s' ""
      ;;
    apt:docker)
      printf '%s' "docker.io"
      ;;
    apt:docker-compose)
      printf '%s' "docker-compose-v2"
      ;;
    apt:helm|apt:kustomize|apt:gh|apt:yq|apt:trivy|apt:tflint|apt:terraform-docs)
      printf '%s' ""
      ;;
    apt:ansible)
      printf '%s' "ansible"
      ;;
    apt:pre-commit)
      printf '%s' "pre-commit"
      ;;
    dnf:awscli)
      printf '%s' "awscli2"
      ;;
    dnf:python)
      printf '%s' "python3"
      ;;
    dnf:kubectl)
      printf '%s' "kubernetes-client"
      ;;
    dnf:antigen)
      printf '%s' "zsh-antigen"
      ;;
    dnf:zoxide)
      printf '%s' "zoxide"
      ;;
    dnf:eza)
      printf '%s' "eza"
      ;;
    dnf:vivid)
      printf '%s' "vivid"
      ;;
    dnf:starship)
      printf '%s' "starship"
      ;;
    dnf:sops)
      printf '%s' ""
      ;;
    dnf:k9s)
      printf '%s' "k9s"
      ;;
    dnf:lazygit)
      printf '%s' "lazygit"
      ;;
    dnf:kubecolor)
      printf '%s' ""
      ;;
    pacman:awscli)
      printf '%s' "aws-cli"
      ;;
    zypper:awscli)
      printf '%s' "aws-cli"
      ;;
    zypper:kubectl)
      printf '%s' "kubernetes-client"
      ;;
    zypper:bat)
      printf '%s' "bat"
      ;;
    zypper:lazygit)
      printf '%s' "lazygit"
      ;;
    zypper:zoxide)
      printf '%s' "zoxide"
      ;;
    zypper:eza)
      printf '%s' "eza"
      ;;
    zypper:vivid)
      printf '%s' "vivid"
      ;;
    zypper:antigen)
      printf '%s' "antigen"
      ;;
    zypper:starship)
      printf '%s' "starship"
      ;;
    zypper:sops)
      printf '%s' ""
      ;;
    zypper:k9s)
      printf '%s' "k9s"
      ;;
    zypper:kubecolor)
      printf '%s' ""
      ;;
    *)
      printf '%s' "$tool"
      ;;
  esac
}

install_yay() {
  if [[ "$PKG_MANAGER" != "pacman" ]]; then
    return
  fi

  if command -v yay >/dev/null 2>&1; then
    log "yay already available."
    return
  fi

  log "Installing yay (AUR helper)."
  if "$SUDO" pacman -S --noconfirm --needed yay; then
    return
  fi

  warn "Installing yay from AUR."
  if [[ $EUID -eq 0 ]]; then
    err "Cannot build yay from AUR when running as root; enable the community repo or rerun as a regular user."
    exit 1
  fi
  "$SUDO" pacman -S --noconfirm --needed git base-devel

  local tmp_dir
  tmp_dir=$(mktemp -d)
  (
    set -e
    trap 'rm -rf "$tmp_dir"' EXIT
    cd "$tmp_dir"
    git clone https://aur.archlinux.org/yay.git
    cd yay
    makepkg -si --noconfirm
  )

  if ! command -v yay >/dev/null 2>&1; then
    err "yay installation failed."
    exit 1
  fi
}

configure_bat() {
  if ! command -v bat >/dev/null 2>&1; then
    warn "bat not found; skipping theme cache build."
    return
  fi

  log "Rebuilding bat theme cache."
  if bat cache --build; then
    log "bat theme cache rebuilt."
  else
    warn "bat cache rebuild failed."
  fi
}

install_core_packages() {
  local tools=(
    curl
    wget
    git
    jq
    python
    less
    rsync
    unzip
    tar
    ripgrep
    fzf
    zsh
    neovim
    kubectl
    k9s
    awscli
    lazygit
    bat
    zoxide
    starship
    kubecolor
    vivid
    eza
    sops
    antigen
    docker
    docker-compose
    helm
    kustomize
    gh
    yq
    trivy
    ansible
    pre-commit
    tflint
    terraform-docs
  )

  if [[ "$PKG_MANAGER" == "pacman" ]]; then
    tools+=(base networkmanager)
  fi

  log "Updating package index using $PKG_MANAGER."
  "${PKG_UPDATE_CMD[@]}"

  if [[ "$PKG_MANAGER" == "pacman" ]]; then
    install_yay
  fi

  for tool in "${tools[@]}"; do
    install_tool "$tool"
  done

  configure_bat
}

install_tool() {
  local tool=$1
  local pkg_name
  pkg_name="$(map_package_name "$tool")"
  local installed=false

  log "Installing $tool"

  if [[ -n "$pkg_name" ]]; then
    if "${PKG_INSTALL_CMD[@]}" "$pkg_name"; then
      installed=true
    elif [[ "$PKG_MANAGER" == "pacman" ]] && command -v yay >/dev/null 2>&1; then
      log "Falling back to yay for $tool ($pkg_name)."
      if yay -S --noconfirm --needed "$pkg_name"; then
        installed=true
      fi
    else
      warn "Package manager failed to install $tool ($pkg_name)."
    fi
  else
    log "Using fallback installer for $tool."
  fi

  if [[ "$installed" == false ]]; then
    if install_tool_fallback "$tool"; then
      installed=true
    fi
  fi

  if [[ "$installed" == true ]]; then
    post_install_adjustments "$tool"
    return 0
  fi

  warn "Unable to install $tool automatically."
  return 1
}

install_tool_fallback() {
  local tool=$1
  case "$tool" in
    awscli)
      install_awscli_bundle
      return $?
      ;;
    kubectl)
      install_kubectl_binary
      return $?
      ;;
    k9s)
      install_tarball_binary "derailed/k9s" "Linux_amd64.tar.gz" "k9s"
      return $?
      ;;
    lazygit)
      install_tarball_binary "jesseduffield/lazygit" "Linux_x86_64.tar.gz" "lazygit"
      return $?
      ;;
    kubecolor)
      install_tarball_binary "hidetatz/kubecolor" "Linux_x86_64.tar.gz" "kubecolor"
      return $?
      ;;
    vivid)
      install_tarball_binary "sharkdp/vivid" "x86_64-unknown-linux-gnu.tar.gz" "vivid"
      return $?
      ;;
    eza)
      install_tarball_binary "eza-community/eza" "x86_64-unknown-linux-gnu.tar.gz" "eza"
      return $?
      ;;
    starship)
      install_starship_binary
      return $?
      ;;
    zoxide)
      install_zoxide_binary
      return $?
      ;;
    sops)
      install_sops_binary
      return $?
      ;;
    helm)
      install_helm_binary
      return $?
      ;;
    kustomize)
      install_kustomize_binary
      return $?
      ;;
    gh)
      install_gh_binary
      return $?
      ;;
    yq)
      install_yq_binary
      return $?
      ;;
    trivy)
      install_trivy_binary
      return $?
      ;;
    tflint)
      install_tflint_binary
      return $?
      ;;
    terraform-docs)
      install_terraform_docs_binary
      return $?
      ;;
    bat)
      install_tarball_binary "sharkdp/bat" "x86_64-unknown-linux-gnu.tar.gz" "bat"
      return $?
      ;;
    *)
      return 1
      ;;
  esac
}

post_install_adjustments() {
  local tool=$1
  case "$tool" in
    bat)
      if ! command -v bat >/dev/null 2>&1 && command -v batcat >/dev/null 2>&1; then
        ensure_local_bin
        ln -sf "$(command -v batcat)" "$HOME/.local/bin/bat"
      fi
      ;;
    zoxide)
      ensure_local_bin
      ;;
  esac
}

download_release_asset() {
  local repo=$1
  local pattern=$2
  local output=$3

  if ! command -v curl >/dev/null 2>&1; then
    warn "curl is required to download GitHub releases."
    return 1
  fi

  if ! command -v python3 >/dev/null 2>&1; then
    warn "python3 is required to parse GitHub release metadata."
    return 1
  fi

  local api_url="https://api.github.com/repos/${repo}/releases/latest"
  local json
  if ! json=$(curl -fsSL -H "Accept: application/vnd.github+json" "$api_url"); then
    warn "Failed to query GitHub releases for ${repo}."
    return 1
  fi

  local url
  if ! url=$(printf '%s' "$json" | python3 -c "
import sys, json
pattern = '$pattern'
data = json.load(sys.stdin)
for asset in data.get('assets', []):
    name = asset.get('name') or ''
    if pattern in name:
        print(asset.get('browser_download_url', ''))
        sys.exit(0)
sys.exit(1)
"); then
    warn "Failed to locate asset matching pattern ${pattern}."
    return 1
  fi

  if [[ -z "$url" ]]; then
    warn "No asset matching pattern ${pattern} found for ${repo}."
    return 1
  fi

  curl -fsSL -o "$output" "$url"
}

install_tarball_binary() {
  local repo=$1
  local pattern=$2
  local binary=$3

  if command -v "$binary" >/dev/null 2>&1; then
    return 0
  fi

  local tmp_dir
  tmp_dir=$(mktemp -d)
  local archive="$tmp_dir/archive"

  if ! download_release_asset "$repo" "$pattern" "$archive"; then
    rm -rf "$tmp_dir"
    return 1
  fi

  if ! tar -xf "$archive" -C "$tmp_dir"; then
    warn "Failed to extract archive for $binary."
    rm -rf "$tmp_dir"
    return 1
  fi

  local binary_path
  binary_path=$(find "$tmp_dir" -type f -name "$binary" -perm -u+x -print -quit)
  if [[ -z "$binary_path" ]]; then
    binary_path=$(find "$tmp_dir" -type f -name "$binary" -print -quit)
  fi

  if [[ -z "$binary_path" ]]; then
    warn "Binary $binary not found in archive."
    rm -rf "$tmp_dir"
    return 1
  fi

  chmod +x "$binary_path"
  if ! $SUDO install -Dm755 "$binary_path" "/usr/local/bin/$binary"; then
    warn "Failed to install $binary to /usr/local/bin."
    rm -rf "$tmp_dir"
    return 1
  fi

  rm -rf "$tmp_dir"
  return 0
}

install_kubectl_binary() {
  if command -v kubectl >/dev/null 2>&1; then
    return 0
  fi
  if ! command -v curl >/dev/null 2>&1; then
    return 1
  fi
  local version
  if ! version=$(curl -fsSL https://dl.k8s.io/release/stable.txt); then
    warn "Unable to determine latest kubectl version."
    return 1
  fi
  local tmp
  tmp=$(mktemp)
  if ! curl -fsSL "https://dl.k8s.io/release/${version}/bin/linux/amd64/kubectl" -o "$tmp"; then
    warn "Failed to download kubectl ${version}."
    rm -f "$tmp"
    return 1
  fi
  chmod +x "$tmp"
  if ! $SUDO install -Dm755 "$tmp" /usr/local/bin/kubectl; then
    warn "Failed to install kubectl."
    rm -f "$tmp"
    return 1
  fi
  rm -f "$tmp"
  return 0
}

install_awscli_bundle() {
  if command -v aws >/dev/null 2>&1; then
    return 0
  fi
  if ! command -v curl >/dev/null 2>&1; then
    return 1
  fi
  local tmp_dir
  tmp_dir=$(mktemp -d)
  local archive="$tmp_dir/awscliv2.zip"
  if ! curl -fsSL "https://awscli.amazonaws.com/awscli-exe-linux-x86_64.zip" -o "$archive"; then
    warn "Failed to download AWS CLI bundle."
    rm -rf "$tmp_dir"
    return 1
  fi
  if ! unzip -q "$archive" -d "$tmp_dir"; then
    warn "Failed to extract AWS CLI bundle."
    rm -rf "$tmp_dir"
    return 1
  fi
  if ! $SUDO "$tmp_dir/aws/install" --bin-dir /usr/local/bin --install-dir /usr/local/aws-cli --update; then
    warn "AWS CLI installer failed."
    rm -rf "$tmp_dir"
    return 1
  fi
  rm -rf "$tmp_dir"
  return 0
}

install_starship_binary() {
  if command -v starship >/dev/null 2>&1; then
    return 0
  fi
  if ! command -v curl >/dev/null 2>&1; then
    return 1
  fi
  if ! curl -fsSL https://starship.rs/install.sh | $SUDO sh -s -- -y >/dev/null; then
    warn "Starship installation script failed."
    return 1
  fi
  return 0
}

install_zoxide_binary() {
  if command -v zoxide >/dev/null 2>&1; then
    return 0
  fi
  if ! command -v curl >/dev/null 2>&1; then
    return 1
  fi
  ensure_local_bin
  if ! curl -sSf https://raw.githubusercontent.com/ajeetdsouza/zoxide/main/install.sh | bash -s -- -b "$HOME/.local/bin" >/dev/null; then
    warn "Failed to install zoxide via upstream script."
    return 1
  fi
  return 0
}

install_sops_binary() {
  if command -v sops >/dev/null 2>&1; then
    return 0
  fi
  local tmp
  tmp=$(mktemp)
  if ! download_release_asset "getsops/sops" "linux.amd64" "$tmp"; then
    rm -f "$tmp"
    return 1
  fi
  chmod +x "$tmp"
  if ! $SUDO install -Dm755 "$tmp" /usr/local/bin/sops; then
    warn "Failed to install sops."
    rm -f "$tmp"
    return 1
  fi
  rm -f "$tmp"
  return 0
}

install_helm_binary() {
  if command -v helm >/dev/null 2>&1; then
    return 0
  fi
  curl -fsSL https://raw.githubusercontent.com/helm/helm/main/scripts/get-helm-3 | bash
}

install_kustomize_binary() {
  if command -v kustomize >/dev/null 2>&1; then
    return 0
  fi
  curl -fsSL https://raw.githubusercontent.com/kubernetes-sigs/kustomize/master/hack/install_kustomize.sh | bash
  if [[ -x "$(pwd)/kustomize" ]]; then
    $SUDO install -Dm755 "$(pwd)/kustomize" /usr/local/bin/kustomize
    rm -f "$(pwd)/kustomize"
  fi
  command -v kustomize >/dev/null 2>&1
}

install_gh_binary() {
  if command -v gh >/dev/null 2>&1; then
    return 0
  fi
  install_tarball_binary "cli/cli" "linux_amd64.tar.gz" "gh"
}

install_yq_binary() {
  if command -v yq >/dev/null 2>&1; then
    return 0
  fi
  install_tarball_binary "mikefarah/yq" "linux_amd64.tar.gz" "yq"
}

install_trivy_binary() {
  if command -v trivy >/dev/null 2>&1; then
    return 0
  fi
  install_tarball_binary "aquasecurity/trivy" "Linux-64bit.tar.gz" "trivy"
}

install_tflint_binary() {
  if command -v tflint >/dev/null 2>&1; then
    return 0
  fi
  install_tarball_binary "terraform-linters/tflint" "linux_amd64.zip" "tflint"
}

install_terraform_docs_binary() {
  if command -v terraform-docs >/dev/null 2>&1; then
    return 0
  fi
  install_tarball_binary "terraform-docs/terraform-docs" "linux-amd64.tar.gz" "terraform-docs"
}

ensure_local_bin() {
  mkdir -p "$HOME/.local/bin"
  case ":$PATH:" in
    *":$HOME/.local/bin:"*) ;;
    *)
      warn "~/.local/bin is not in PATH; add it to your shell configuration for immediate access."
      ;;
  esac
}

sync_git_repo() {
  local repo_url=$1
  local destination=$2
  if [[ -d "$destination/.git" ]]; then
    log "Updating repository at $destination."
    git -C "$destination" fetch --tags --prune
    git -C "$destination" pull --ff-only
  else
    log "Cloning $repo_url into $destination."
    git clone "$repo_url" "$destination"
  fi
}

mirror_configuration() {
  local script_path="${BASH_SOURCE[0]:-$0}"
  local script_dir
  script_dir="$(cd "$(dirname "$script_path")" && pwd)"
  local repo_root
  repo_root="$(cd "$script_dir/.." && pwd)"
  local repo_config_dir="$repo_root/.config"
  if [[ -d "$repo_config_dir" ]]; then
    if ! command -v rsync >/dev/null 2>&1; then
      warn "rsync not available; skipping .config sync."
    else
      mkdir -p "$HOME/.config"
      log "Syncing repository .config to \$HOME (overwriting existing files)."
      rsync -a --checksum --delete "$repo_config_dir/" "$HOME/.config/"
    fi
  else
    warn "Repository .config directory not found; skipping copy."
  fi

  local da_source
  da_source="$repo_root/scripts/da"
  local da_target="$HOME/.config/zsh/include"
  if [[ -d "$da_source" ]]; then
    if ! command -v rsync >/dev/null 2>&1; then
      warn "rsync not available; skipping da sync."
      return
    fi
    mkdir -p "$da_target"
    log "Copying scripts/da into $da_target (overwriting existing files)."
    rsync -a --checksum --delete "$da_source/" "$da_target/da/"
  else
    warn "scripts/da directory not found; skipping copy."
  fi

  local zshenv_backup="$repo_config_dir/zsh/zshenvbackup"
  if [[ -f "$zshenv_backup" ]]; then
    log "Installing .zshenv from repository snapshot."
    cp -f "$zshenv_backup" "$HOME/.zshenv"
  else
    warn "zshenv backup not found; skipping .zshenv installation."
  fi
}

install_tfenv() {
  install_tfenv_from_git
}

install_tfenv_from_git() {
  local install_dir="$HOME/.tfenv"
  sync_git_repo "https://github.com/tfutils/tfenv.git" "$install_dir"

  ensure_local_bin
  ln -sf "$install_dir/bin/tfenv" "$HOME/.local/bin/tfenv"
  ln -sf "$install_dir/bin/terraform" "$HOME/.local/bin/terraform"

  log "Installing latest Terraform via tfenv."
  "$install_dir/bin/tfenv" install latest
  "$install_dir/bin/tfenv" use latest
}

install_tgenv() {
  install_tgenv_from_git
}

install_tgenv_from_git() {
  local install_dir="$HOME/.tgenv"
  sync_git_repo "https://github.com/cunymatthieu/tgenv.git" "$install_dir"

  ensure_local_bin
  ln -sf "$install_dir/bin/tgenv" "$HOME/.local/bin/tgenv"
  ln -sf "$install_dir/bin/terragrunt" "$HOME/.local/bin/terragrunt"

  log "Installing latest Terragrunt via tgenv."
  "$install_dir/bin/tgenv" install latest
  "$install_dir/bin/tgenv" use latest
}

set_default_shell() {
  local zsh_path
  zsh_path=$(command -v zsh)
  if [[ -z "$zsh_path" ]]; then
    err "zsh not found in PATH after installation."
    return 1
  fi

  local current_shell
  current_shell=$(getent passwd "$USER" | cut -d: -f7)
  if [[ "$current_shell" == "$zsh_path" ]]; then
    log "Default shell already set to zsh."
    return
  fi

  log "Setting default shell to $zsh_path."
  if $SUDO chsh -s "$zsh_path" "$USER"; then
    log "Default shell set to zsh. Changes take effect on next login."
  else
    warn "Failed to change default shell automatically. Run 'chsh -s \"$zsh_path\" \"$USER\"' manually."
  fi
}

main() {
  require_wsl
  require_root_tools
  detect_package_manager
  install_core_packages
  install_tfenv
  install_tgenv
  set_default_shell
  mirror_configuration
  log "Setup complete."
}

main "$@"