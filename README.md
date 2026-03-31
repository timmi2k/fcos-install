# fcos-install.sh

Interactive installer script for [Fedora CoreOS](https://fedoraproject.org/coreos/). Walks you through disk selection, user setup, networking, updates, and more — then generates a Butane/Ignition config and runs `coreos-installer` automatically.

## Features

- **Disk selection** — lists available disks and confirms before wiping
- **User & SSH keys** — import SSH keys from GitHub, GitLab, a file, or enter directly; optional password fallback
- **Networking** — DHCP or static IP with full NetworkManager configuration
- **Update strategy** — choose between fully automatic, maintenance window, stage-only, or disabled (Zincati)
- **Firewall** — optional SSH-only iptables ruleset (everything else DROP)
- **SSH hardening** — disable root login, agent forwarding, custom port
- **Advanced options:**
  - LUKS encryption (TPM2 + passphrase fallback)
  - Separate `/var` partition (optionally LUKS-encrypted)
  - Extra kernel arguments
  - Podman Quadlet containers (auto-start on boot)

## Prerequisites

The script is meant to run on a **Fedora CoreOS live environment** which ships with `butane` and `coreos-installer`. If `butane` is not found, the script will attempt to download it automatically.

## Installation

### 1. Boot the Fedora CoreOS live ISO

Download the live ISO from [https://fedoraproject.org/coreos/download](https://fedoraproject.org/coreos/download) and boot from it (USB, PXE, etc.).

### 2. Set up SSH access to the live environment

From the live system console:

```bash
# Create .ssh directory for the core user
mkdir -p ~/.ssh

# Import your SSH public keys from GitHub (replace USERNAME with your GitHub handle)
curl -s https://github.com/USERNAME.keys >> ~/.ssh/authorized_keys
chmod 600 ~/.ssh/authorized_keys
```

Now find the machine's IP address:

```bash
ip addr
```

### 3. SSH into the live system

From your workstation:

```bash
ssh core@<LIVE_SYSTEM_IP>
```

### 4. Get the script onto the live system

Paste or download the script:

```bash
nano fcos-install.sh
# Paste the script contents, save and exit (Ctrl+O, Enter, Ctrl+X)
```

Or download it directly if you have it hosted:

```bash
curl -sLO https://raw.githubusercontent.com/USERNAME/fcos-script/main/fcos-install.sh
```

### 5. Run the installer

```bash
chmod +x fcos-install.sh
sudo ./fcos-install.sh
```

Follow the interactive prompts. The script will:

1. Ask you to select a target disk
2. Configure hostname, user, and SSH keys
3. Set up networking (DHCP or static)
4. Choose an update stream and strategy
5. Configure timezone, firewall, and SSH hardening
6. Optionally configure LUKS, /var partition, kernel args, and Quadlets
7. Show a summary and ask for confirmation
8. Generate a Butane config, transpile it to Ignition, and run `coreos-installer`

### 6. Reboot

After installation completes, remove the installation media and reboot:

```bash
sudo systemctl reboot
```

## Post-install

Useful commands after booting into the installed system:

```bash
# Deployment status
rpm-ostree status

# Manually stage an update
rpm-ostree upgrade

# Roll back to previous deployment
rpm-ostree rollback

# Check Zincati (auto-update agent)
systemctl status zincati
```

Configuration files on the installed system:

| Path | Purpose |
|------|---------|
| `/etc/zincati/config.d/*.toml` | Update strategy |
| `/etc/ssh/sshd_config.d/` | SSH hardening |
| `/etc/iptables/rules.v4` | Firewall rules (if enabled) |
| `/etc/containers/systemd/` | Quadlet containers (if configured) |

## License

GPL 3.0
