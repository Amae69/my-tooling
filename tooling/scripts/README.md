# Scripts

This directory contains the automation used to bootstrap local development
environments and provides the `da` helper suite.

## `setup.sh`

`setup.sh` is a WSL-focused bootstrap script that prepares an environment with
all required command-line tools and configuration.

### Usage

```bash
./setup.sh
```

Run the script inside your target WSL distro as the desired user. It is safe to
re-run; installations are idempotent and upgrades are applied when necessary.

### Behaviour

- **Distribution detection**: Arch/Manjaro keep using `pacman` (with an
  automatic fallback to `yay` for AUR packages). Ubuntu/Debian use `apt`,
  Fedora/RHEL/CentOS use `dnf`, and openSUSE/SLES use `zypper`.
- **Tooling install**: Installs or upgrades `kubectl`, `k9s`, `awscli`, `lazygit`,
  `neovim`, `bat`, `vivid`, `zoxide`, `zsh`, `starship`, `git`, `curl`, `jq`,
  `python`, `less`, `wget`, `unzip`, `eza`, `kubecolor`, `ripgrep`, `antigen`,
  `fzf`, `sops`, and `rsync`. Packages are installed via the native package
  manager where available; when a package is missing, the script downloads the
  latest upstream release (for example `kubectl`, `awscli`, `lazygit`,
  `kubecolor`, `eza`, `vivid`, or `starship`) and installs the binary directly
  via `curl` and `python3`.
- **Arch prerequisites**: Arch-based distros also ensure the `base` and
  `networkmanager` packages are installed.
- **Terraform tooling**: Installs `tfenv` and `tgenv` from their Git
  repositories, symlinks them into `~/.local/bin`, and installs the latest
  Terraform and Terragrunt releases.
- **Shell configuration**: Ensures Zsh is installed and, when possible, sets it
  as the default shell. Rebuilds the `bat` theme cache via `bat cache --build`
  after installation.
- **Config sync**: Mirrors the repository’s `.config` directory into
  `~/.config` (using `rsync --checksum --delete` so local copies are overwritten)
  and copies the contents of `scripts/da` into `~/.config/zsh/include/da`.
- **Zsh bootstrap**: Copies `.config/zsh/zshenvbackup` into `$HOME` as `.zshenv`
  so Zsh picks up the repo-provided environment defaults.
- **Browser integration**: Configures the shell to launch AWS SSO logins via
  `powershell.exe Start-Process`, opening URLs in the Windows default browser
  without relying on the discontinued `wslu` package.

If the script cannot change your login shell automatically, rerun `chsh -s`
manually after completion.

## `da`

The `da` subdirectory contains the AWS SSO helper sourced by developer shells.
See `scripts/da/README.md` for detailed usage instructions, configuration
options, and troubleshooting tips.
