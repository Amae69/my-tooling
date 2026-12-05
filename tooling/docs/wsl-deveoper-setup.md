# WSL Developer Setup for the Tooling Repository

## Audience & Scope

Use this runbook when onboarding a Windows developer who wants to work on the `tooling` repository inside the Windows Subsystem for Linux (WSL). It covers choosing and installing a WSL distribution, preparing Git with the Windows Credential Manager (GCM), cloning the repository, running the setup script, and final restart steps.

---

## 1. Prerequisites

- **Operating system:** Windows 10 22H2 (Build 19045) or Windows 11 22H2+, with BIOS/UEFI virtualization enabled.
- **Administrator rights:** Required to enable optional Windows features and install distributions.
- **Terminal:** Windows Terminal (recommended) or another emulator that supports WSL profiles.
- **Git + Credential Manager:** Install [Git for Windows](https://git-scm.com/download/win) and ensure the installer keeps **Git Credential Manager** enabled. GCM stores credentials securely in the Windows Credential Manager and can be reused inside WSL.

### Verify Git & Credential Manager on Windows

```powershell
git --version
git config --global credential.helper
```

Expected output for the credential helper is `manager` or `manager-core`. If it is not enabled, run:

```powershell
git config --global credential.helper manager-core
```

---

## 2. Enable WSL & Virtualization Features

Open an elevated PowerShell (Run as Administrator) and run:

```powershell
wsl --install
```

This single command enables the **Virtual Machine Platform** and **Windows Subsystem for Linux** features, downloads the latest WSL kernel, and installs the default distribution (usually Ubuntu 22.04 on current builds).

If `wsl --install` is not available (older Windows 10 builds), enable the features manually and reboot:

```powershell
dism.exe /online /enable-feature /featurename:Microsoft-Windows-Subsystem-Linux /all /norestart
dism.exe /online /enable-feature /featurename:VirtualMachinePlatform /all /norestart
wsl --set-default-version 2
Restart-Computer
```

After the reboot, confirm the installation status:

```powershell
wsl --status
```

---

## 3. Discover Available Distributions

List distributions that can be installed via the command line:

```powershell
wsl --list --online
```

To search for a specific family (for example, Debian-based distros):

```powershell
wsl --list --online | Select-String debian
```

You can also browse and install distributions from the Microsoft Store if you prefer a graphical experience.

---

## 4. Install or Switch Distributions

Install a distribution of your choice (replace `Ubuntu-22.04` with any name returned by `--list --online`):

```powershell
wsl --install -d Ubuntu-22.04
```

If you have already installed WSL and only want to add a new distro, omit `--install`:

```powershell
wsl --install --no-launch
wsl --list --verbose
wsl --set-default <DistributionName>
```

To change the default WSL version for future distributions:

```powershell
wsl --set-default-version 2
```

---

## 5. First-Run Tasks Inside the Distro

After installation, launch the distribution (either from the Start menu or `wsl -d <DistributionName>`). Complete the prompts to create a Unix username and password, then update packages:

```bash
sudo apt update && sudo apt upgrade -y           # Debian/Ubuntu example
```

Install Git inside the distro (if not already available):

```bash
sudo apt install -y git                          # Use the package manager that matches your distro
git --version
```

### Connect WSL Git to the Windows Credential Manager

The Git Credential Manager (GCM) shipped with Git for Windows can be reused inside WSL:

```bash
git config --global credential.helper manager-core
git-credential-manager configure
```

If `git-credential-manager` is not found, install the latest Linux release from the [GCM project](https://github.com/git-credential-manager/git-credential-manager/releases) and rerun the configure command.

Finally, set your Git identity:

```bash
git config --global user.name "Your Name"
git config --global user.email "your.email@example.com"
```

---

## 6. Prepare a Workspace Folder

Inside the WSL distribution, create a directory where you will keep your repositories (example uses `~/workspace`):

```bash
mkdir -p ~/workspace
cd ~/workspace
```

---

## 7. Clone the Tooling Repository

Use whichever Git protocol your organization prefers (HTTPS with GCM or SSH). Example using HTTPS with credential manager support:

```bash
git clone https://<your-company-host>/tooling.git
cd tooling
```

If you prefer SSH, ensure your keys are available to the agent that GCM manages or copied into WSL before cloning.

---

## 8. Run the Setup Script

Execute the repository's setup script to install dependencies and configure the environment:

```bash
chmod +x scripts/setup.sh    # One-time permission fix, if needed
./scripts/setup.sh
```

Monitor the output for prompts or errors. Resolve any missing dependencies the script reports before proceeding.

---

## 9. Restart Your Terminal Emulator

After the setup completes, close every WSL/terminal window to reload environment variables and shell initialization files. For a clean restart:

```powershell
wsl --shutdown
```

Then reopen your terminal (Windows Terminal, VS Code, JetBrains, etc.) and launch the distribution again.

---

## 10. Validation Checklist

- `wsl --list --verbose` shows the expected distribution running on version 2.
- `git --version` and `git config credential.helper` inside the distro return the correct values.
- `./scripts/setup.sh` completes without errors.
- Opening a new terminal session loads the repository without warnings.

If any step fails, capture the command output and reach out to the tooling maintainers for assistance.
