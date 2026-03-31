#!/usr/bin/env bash
#
# fcos-installer.sh — Interactive Fedora CoreOS Installer
#
# Interactively prompts for disk, hostname, user, SSH key, network
# configuration and generates a Butane config. Then runs coreos-installer.
#
# Prerequisites (on the live system):
#   - butane          (transpile Butane config → Ignition)
#   - coreos-installer
#   - lsblk, ip, etc. (standard tools)
#
# Usage:
#   chmod +x fcos-installer.sh
#   sudo ./fcos-installer.sh
#
set -euo pipefail

# ─────────────────────────────────────────────
#  Colors & helpers
# ─────────────────────────────────────────────
RED='\033[0;31m'
GREEN='\033[0;32m'
CYAN='\033[0;36m'
YELLOW='\033[1;33m'
BOLD='\033[1m'
NC='\033[0m'

info()    { echo -e "${CYAN}[INFO]${NC}  $*"; }
success() { echo -e "${GREEN}[OK]${NC}    $*"; }
warn()    { echo -e "${YELLOW}[WARN]${NC}  $*"; }
error()   { echo -e "${RED}[ERROR]${NC} $*"; exit 1; }

prompt() {
    local var_name="$1" prompt_text="$2" default="${3:-}"
    local input
    if [[ -n "$default" ]]; then
        echo -en "${BOLD}${prompt_text}${NC} [${default}]: "
    else
        echo -en "${BOLD}${prompt_text}${NC}: "
    fi
    read -r input
    eval "$var_name=\"${input:-$default}\""
}

prompt_yn() {
    local var_name="$1" prompt_text="$2" default="${3:-y}"
    local input
    if [[ "$default" == "y" ]]; then
        echo -en "${BOLD}${prompt_text}${NC} [Y/n]: "
    else
        echo -en "${BOLD}${prompt_text}${NC} [y/N]: "
    fi
    read -r input
    input="${input:-$default}"
    case "${input,,}" in
        y|yes) eval "$var_name=true" ;;
        *)     eval "$var_name=false" ;;
    esac
}

# ─────────────────────────────────────────────
#  Root check
# ─────────────────────────────────────────────
if [[ $EUID -ne 0 ]]; then
    error "This script must be run as root (sudo)."
fi

echo ""
echo -e "${BOLD}╔══════════════════════════════════════════════════╗${NC}"
echo -e "${BOLD}║     Fedora CoreOS — Interactive Installer        ║${NC}"
echo -e "${BOLD}╚══════════════════════════════════════════════════╝${NC}"
echo ""

# ═════════════════════════════════════════════
#  1. Select disk
# ═════════════════════════════════════════════
info "Available disks:"
echo ""
lsblk -d -o NAME,SIZE,MODEL,TYPE | grep -E "disk" || true
echo ""

AVAILABLE_DISKS=($(lsblk -d -n -o NAME,TYPE | awk '$2=="disk"{print "/dev/"$1}'))

if [[ ${#AVAILABLE_DISKS[@]} -eq 0 ]]; then
    error "No disks found!"
fi

echo -e "Detected devices: ${CYAN}${AVAILABLE_DISKS[*]}${NC}"
echo ""
prompt INSTALL_DISK "Install to which disk? (e.g. /dev/sda)" "${AVAILABLE_DISKS[0]}"

if [[ ! -b "$INSTALL_DISK" ]]; then
    error "'$INSTALL_DISK' is not a valid block device!"
fi

echo ""
warn "WARNING: All data on ${INSTALL_DISK} will be ERASED!"
prompt_yn CONFIRM_WIPE "Continue?" "n"
if [[ "$CONFIRM_WIPE" != "true" ]]; then
    error "Aborted."
fi

# ═════════════════════════════════════════════
#  2. Hostname
# ═════════════════════════════════════════════
echo ""
prompt HOSTNAME "Hostname for the system" "fcos-server"

# ═════════════════════════════════════════════
#  3. User & SSH key
# ═════════════════════════════════════════════
echo ""
info "User configuration"
prompt USERNAME "Username" "core"

echo ""
info "SSH Public Key — choose a method:"
echo ""
echo -e "  ${CYAN}1)${NC} Import from GitHub       (gh:username)"
echo -e "  ${CYAN}2)${NC} Import from GitLab       (gl:username)"
echo -e "  ${CYAN}3)${NC} Enter key directly       (ssh-ed25519 AAAA...)"
echo -e "  ${CYAN}4)${NC} Read from file           (/path/to/id_ed25519.pub)"
echo -e "  ${CYAN}5)${NC} Skip                     (no SSH key)"
echo ""
prompt SSH_METHOD "Selection [1-5]" "1"

SSH_KEYS=()

case "$SSH_METHOD" in
    1)
        prompt GH_USER "GitHub username" ""
        if [[ -z "$GH_USER" ]]; then error "No GitHub username provided!"; fi
        info "Fetching SSH keys from https://github.com/${GH_USER}.keys ..."
        GH_KEYS=$(curl -sf "https://github.com/${GH_USER}.keys" 2>/dev/null) || true
        if [[ -z "$GH_KEYS" ]]; then
            error "No keys found for GitHub user '${GH_USER}'."
        fi
        while IFS= read -r line; do [[ -n "$line" ]] && SSH_KEYS+=("$line"); done <<< "$GH_KEYS"
        success "${#SSH_KEYS[@]} SSH key(s) imported from GitHub."
        ;;
    2)
        prompt GL_USER "GitLab username" ""
        prompt GL_HOST "GitLab host" "gitlab.com"
        if [[ -z "$GL_USER" ]]; then error "No GitLab username provided!"; fi
        info "Fetching SSH keys from https://${GL_HOST}/${GL_USER}.keys ..."
        GL_KEYS=$(curl -sf "https://${GL_HOST}/${GL_USER}.keys" 2>/dev/null) || true
        if [[ -z "$GL_KEYS" ]]; then
            error "No keys found for GitLab user '${GL_USER}' on ${GL_HOST}."
        fi
        while IFS= read -r line; do [[ -n "$line" ]] && SSH_KEYS+=("$line"); done <<< "$GL_KEYS"
        success "${#SSH_KEYS[@]} SSH key(s) imported from GitLab."
        ;;
    3)
        prompt SSH_DIRECT "SSH Public Key" ""
        [[ -n "$SSH_DIRECT" ]] && SSH_KEYS+=("$SSH_DIRECT") && success "SSH key added."
        ;;
    4)
        prompt SSH_FILE "Path to public key file" "$HOME/.ssh/id_ed25519.pub"
        if [[ -f "$SSH_FILE" ]]; then
            while IFS= read -r line; do
                [[ -n "$line" && "$line" != \#* ]] && SSH_KEYS+=("$line")
            done < "$SSH_FILE"
            success "${#SSH_KEYS[@]} SSH key(s) read from file."
        else
            warn "File '${SSH_FILE}' not found!"
        fi
        ;;
    5) info "SSH key skipped." ;;
    *) warn "Invalid selection, SSH key skipped." ;;
esac

if [[ ${#SSH_KEYS[@]} -gt 0 ]]; then
    echo ""
    info "Imported SSH keys:"
    for i in "${!SSH_KEYS[@]}"; do
        KEY_PREVIEW=$(echo "${SSH_KEYS[$i]}" | awk '{printf "%s %s...%s", $1, substr($2,1,20), ($3 ? " ("$3")" : "")}')
        echo -e "  ${GREEN}[$((i+1))]${NC} ${KEY_PREVIEW}"
    done
fi

if [[ ${#SSH_KEYS[@]} -eq 0 ]]; then
    echo ""
    warn "No SSH key configured!"
    prompt_yn SET_PASSWORD "Set a password instead?" "y"
    if [[ "$SET_PASSWORD" == "true" ]]; then
        echo -en "${BOLD}Enter password: ${NC}"
        read -rs PASSWORD_PLAIN
        echo ""
        echo -en "${BOLD}Repeat password: ${NC}"
        read -rs PASSWORD_CONFIRM
        echo ""
        [[ "$PASSWORD_PLAIN" != "$PASSWORD_CONFIRM" ]] && error "Passwords do not match!"
        PASSWORD_HASH=$(openssl passwd -6 "$PASSWORD_PLAIN")
        success "Password hash generated."
    else
        warn "Neither SSH key nor password set — access will be difficult!"
    fi
else
    SET_PASSWORD=false
    PASSWORD_HASH=""
fi

# ═════════════════════════════════════════════
#  4. Network configuration
# ═════════════════════════════════════════════
echo ""
info "Network configuration"
echo ""
info "Available network interfaces:"
ip -o link show | awk -F': ' '{print $2}' | grep -v "^lo$" || true
echo ""

prompt_yn USE_STATIC "Use static IP? (No = DHCP)" "n"

if [[ "$USE_STATIC" == "true" ]]; then
    DEFAULT_IFACE=$(ip -o link show | awk -F': ' '{print $2}' | grep -v "^lo$" | head -1)
    prompt NET_IFACE    "Network interface"                              "${DEFAULT_IFACE:-eth0}"
    prompt STATIC_IP    "IP address with CIDR (e.g. 192.168.1.100/24)"  ""
    prompt GATEWAY      "Gateway"                                        ""
    prompt DNS_SERVERS  "DNS servers (comma-separated)"                  "1.1.1.1,9.9.9.9"
fi

# ═════════════════════════════════════════════
#  5. Update stream & auto-updates
# ═════════════════════════════════════════════
echo ""
info "Update stream"
echo ""
echo -e "  ${CYAN}1)${NC} stable    (recommended — tested, stable updates)"
echo -e "  ${CYAN}2)${NC} testing   (next stable candidate, ~2 weeks ahead)"
echo -e "  ${CYAN}3)${NC} next      (experimental, next Fedora version)"
echo ""
prompt STREAM_MODE "Selection [1-3]" "1"
case "$STREAM_MODE" in
    1) STREAM="stable" ;; 2) STREAM="testing" ;; 3) STREAM="next" ;; *) STREAM="stable" ;;
esac

echo ""
info "Auto-updates (Zincati)"
echo ""
echo -e "  ${CYAN}1)${NC} Fully automatic      (updates are staged + rebooted immediately)"
echo -e "  ${CYAN}2)${NC} Maintenance window   (stage immediately, reboot only in time window)"
echo -e "  ${CYAN}3)${NC} Stage only           (stage updates, reboot manually / via cron)"
echo -e "  ${CYAN}4)${NC} Disabled             (no staging, no reboot — not recommended)"
echo ""
prompt UPDATE_MODE "Selection [1-4]" "2"

UPDATE_DAY="" ; UPDATE_TIME="" ; UPDATE_LENGTH=""
if [[ "$UPDATE_MODE" == "2" ]]; then
    echo ""
    info "Configure maintenance window"
    echo -e "  Days: ${CYAN}Mon Tue Wed Thu Fri Sat Sun${NC}  (multiple with comma)"
    echo ""
    prompt UPDATE_DAY    "Day(s) for reboot"              "Sun"
    prompt UPDATE_TIME   "Start time (HH:MM, 24h format)" "06:00"
    prompt UPDATE_LENGTH "Window duration in minutes"      "120"
fi

# ═════════════════════════════════════════════
#  6. Timezone, services & SSH hardening
# ═════════════════════════════════════════════
echo ""
info "Timezone"
CURRENT_TZ=$(timedatectl show -p Timezone --value 2>/dev/null || echo "UTC")
prompt TIMEZONE "Timezone (e.g. Europe/Berlin, America/New_York)" "${CURRENT_TZ}"

echo ""
prompt_yn ENABLE_PODMAN "Enable Podman socket (for remote API)?" "y"

echo ""
info "Firewall configuration"
echo ""
echo -e "  ${CYAN}1)${NC} No firewall    (all ports open, manage it yourself)"
echo -e "  ${CYAN}2)${NC} SSH-only       (only SSH open, everything else DROP)"
echo ""
prompt FIREWALL_MODE "Selection [1-2]" "1"

echo ""
info "SSH hardening"
echo -e "  FCOS disables password auth by default."
echo ""
prompt_yn SSH_HARDEN_ROOT   "Disable root login via SSH?"              "y"
prompt_yn SSH_HARDEN_AGENT  "Disable SSH agent forwarding?"            "y"
prompt SSH_PORT             "SSH port (22 = default)"                  "22"

# ═════════════════════════════════════════════
#  7. Advanced options
# ═════════════════════════════════════════════
echo ""
echo -e "${BOLD}╔══════════════════════════════════════════════════╗${NC}"
echo -e "${BOLD}║              Advanced Options                    ║${NC}"
echo -e "${BOLD}╚══════════════════════════════════════════════════╝${NC}"
echo ""
echo -e "  Includes: LUKS encryption, separate /var partition,"
echo -e "  kernel arguments, automatic containers (Quadlets)."
echo ""
prompt_yn SHOW_ADVANCED "Configure advanced options?" "n"

ENABLE_LUKS=false ; LUKS_PASSPHRASE=""
ENABLE_VAR_PARTITION=false ; VAR_PARTITION_SIZE="0"
KERNEL_ARGS_EXTRA=""
QUADLET_CONTAINERS=()

if [[ "$SHOW_ADVANCED" == "true" ]]; then

    # --- LUKS ---
    echo ""
    info "LUKS disk encryption (root partition)"
    echo -e "  Encrypts the root partition with LUKS2 + TPM2."
    echo -e "  TPM2 auto-unlocks at boot — if TPM is unavailable"
    echo -e "  (VM, hardware swap), the passphrase is used as fallback."
    echo ""
    prompt_yn ENABLE_LUKS "Enable LUKS encryption?" "n"

    if [[ "$ENABLE_LUKS" == "true" ]]; then
        echo -en "${BOLD}LUKS passphrase: ${NC}"
        read -rs LUKS_PASSPHRASE
        echo ""
        echo -en "${BOLD}Repeat passphrase: ${NC}"
        read -rs LUKS_CONFIRM
        echo ""
        [[ "$LUKS_PASSPHRASE" != "$LUKS_CONFIRM" ]] && error "Passphrases do not match!"
        success "LUKS passphrase set."
    fi

    # --- Separate /var ---
    echo ""
    info "Separate /var partition"
    echo -e "  Container data, logs and volumes on a dedicated partition."
    echo ""
    ENCRYPT_VAR=false
    if [[ "$ENABLE_LUKS" == "true" ]]; then
        warn "Separate /var partition is not available when LUKS is enabled."
        echo -e "  /var lives on the encrypted root partition — already protected."
        ENABLE_VAR_PARTITION=false
    else
        prompt_yn ENABLE_VAR_PARTITION "Create separate /var partition?" "n"
        if [[ "$ENABLE_VAR_PARTITION" == "true" ]]; then
            prompt VAR_PARTITION_SIZE "Size in MiB (0 = remaining space)" "0"
        fi
    fi

    # --- Kernel arguments ---
    echo ""
    info "Kernel arguments"
    echo -e "  Examples: ${CYAN}mitigations=auto,nosmt${NC}  ${CYAN}console=ttyS0,115200${NC}"
    echo ""
    prompt KERNEL_ARGS_EXTRA "Additional kernel arguments (empty = none)" ""

    # --- Quadlets ---
    echo ""
    info "Automatic containers (Podman Quadlets)"
    echo -e "  Container images comma-separated, e.g.:"
    echo -e "    ${CYAN}docker.io/library/nginx:latest,docker.io/library/redis:alpine${NC}"
    echo ""
    prompt QUADLET_INPUT "Container images (empty = none)" ""
    if [[ -n "${QUADLET_INPUT:-}" ]]; then
        IFS=',' read -ra QUADLET_CONTAINERS <<< "$QUADLET_INPUT"
    fi

fi

# ═════════════════════════════════════════════
#  8. Summary
# ═════════════════════════════════════════════
echo ""
echo -e "${BOLD}╔══════════════════════════════════════════════════════╗${NC}"
echo -e "${BOLD}║                     Summary                          ║${NC}"
echo -e "${BOLD}╠══════════════════════════════════════════════════════╣${NC}"
echo -e "  Disk:           ${CYAN}${INSTALL_DISK}${NC}"
echo -e "  Hostname:       ${CYAN}${HOSTNAME}${NC}"
echo -e "  User:           ${CYAN}${USERNAME}${NC}"
[[ ${#SSH_KEYS[@]} -gt 0 ]] && \
echo -e "  SSH keys:       ${CYAN}${#SSH_KEYS[@]} key(s) imported${NC}"
[[ "${SET_PASSWORD:-false}" == "true" ]] && \
echo -e "  Password:       ${CYAN}(set)${NC}"
if [[ "${USE_STATIC}" == "true" ]]; then
echo -e "  Network:        ${CYAN}Static — ${STATIC_IP} via ${NET_IFACE}${NC}"
echo -e "  Gateway:        ${CYAN}${GATEWAY}${NC}"
echo -e "  DNS:            ${CYAN}${DNS_SERVERS}${NC}"
else
echo -e "  Network:        ${CYAN}DHCP${NC}"
fi
echo -e "  Stream:         ${CYAN}${STREAM}${NC}"
echo -e "  Auto-updates:   ${CYAN}$(case $UPDATE_MODE in
    1) echo "Fully automatic";;
    2) echo "Maintenance window (${UPDATE_DAY} ${UPDATE_TIME}, ${UPDATE_LENGTH}min)";;
    3) echo "Stage only, manual reboot";;
    4) echo "Disabled";;
esac)${NC}"
echo -e "  Timezone:       ${CYAN}${TIMEZONE}${NC}"
echo -e "  Podman socket:  ${CYAN}${ENABLE_PODMAN}${NC}"
if [[ "$FIREWALL_MODE" == "2" ]]; then
echo -e "  Firewall:       ${CYAN}SSH-only (port ${SSH_PORT}, rest DROP)${NC}"
else
echo -e "  Firewall:       ${CYAN}none${NC}"
fi
echo -e "  SSH port:       ${CYAN}${SSH_PORT}${NC}"
echo -e "  Root login:     ${CYAN}$(if [[ "$SSH_HARDEN_ROOT" == "true" ]]; then echo "disabled"; else echo "allowed"; fi)${NC}"
if [[ "$SHOW_ADVANCED" == "true" ]]; then
echo -e "${BOLD}  ── Advanced ────────────────────────────────────────${NC}"
echo -e "  LUKS:           ${CYAN}${ENABLE_LUKS}$(if [[ "$ENABLE_LUKS" == "true" ]]; then echo " (TPM2 + passphrase fallback)"; fi)${NC}"
echo -e "  /var partition:  ${CYAN}${ENABLE_VAR_PARTITION}$(if [[ "$ENABLE_VAR_PARTITION" == "true" && "$VAR_PARTITION_SIZE" != "0" ]]; then echo " (${VAR_PARTITION_SIZE} MiB)"; elif [[ "$ENABLE_VAR_PARTITION" == "true" ]]; then echo " (max)"; fi)$(if [[ "$ENABLE_LUKS" == "true" && "$ENABLE_VAR_PARTITION" != "true" ]]; then echo " (on encrypted root)"; fi)${NC}"
[[ -n "$KERNEL_ARGS_EXTRA" ]] && \
echo -e "  Kernel args:    ${CYAN}${KERNEL_ARGS_EXTRA}${NC}"
[[ ${#QUADLET_CONTAINERS[@]} -gt 0 ]] && \
echo -e "  Quadlets:       ${CYAN}${#QUADLET_CONTAINERS[@]} container(s)${NC}"
fi
echo -e "${BOLD}╚══════════════════════════════════════════════════════╝${NC}"
echo ""

prompt_yn FINAL_CONFIRM "Start installation?" "n"
[[ "$FINAL_CONFIRM" != "true" ]] && error "Aborted."

# ═════════════════════════════════════════════
#  9. Generate Butane config
# ═════════════════════════════════════════════
BUTANE_FILE="/tmp/fcos-config.bu"
IGNITION_FILE="/tmp/fcos-config.ign"

info "Generating Butane configuration..."

# --- Firewall (iptables) ---
FIREWALL_FILES="" ; FIREWALL_UNITS=""
if [[ "$FIREWALL_MODE" == "2" ]]; then
    FIREWALL_FILES=$(cat <<FFEOF

    - path: /etc/iptables/rules.v4
      mode: 0644
      contents:
        inline: |
          *filter
          :INPUT DROP [0:0]
          :FORWARD DROP [0:0]
          :OUTPUT ACCEPT [0:0]
          -A INPUT -i lo -j ACCEPT
          -A INPUT -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT
          -A INPUT -p icmp -j ACCEPT
          -A INPUT -p tcp --dport ${SSH_PORT} -m conntrack --ctstate NEW -j ACCEPT
          COMMIT

    - path: /etc/iptables/rules.v6
      mode: 0644
      contents:
        inline: |
          *filter
          :INPUT DROP [0:0]
          :FORWARD DROP [0:0]
          :OUTPUT ACCEPT [0:0]
          -A INPUT -i lo -j ACCEPT
          -A INPUT -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT
          -A INPUT -p ipv6-icmp -j ACCEPT
          -A INPUT -p tcp --dport ${SSH_PORT} -m conntrack --ctstate NEW -j ACCEPT
          COMMIT

    - path: /usr/local/bin/load-iptables.sh
      mode: 0755
      contents:
        inline: |
          #!/bin/bash
          /usr/sbin/iptables-restore < /etc/iptables/rules.v4
          [ -x /usr/sbin/ip6tables-restore ] && /usr/sbin/ip6tables-restore < /etc/iptables/rules.v6
FFEOF
)
    FIREWALL_UNITS=$(cat <<'FUEOF'

    - name: iptables-restore.service
      enabled: true
      contents: |
        [Unit]
        Description=Load iptables rules
        Before=network-pre.target
        Wants=network-pre.target

        [Service]
        Type=oneshot
        ExecStart=/usr/local/bin/load-iptables.sh
        RemainAfterExit=true

        [Install]
        WantedBy=multi-user.target
FUEOF
)
fi

# --- SSH hardening ---
SSH_HARDENING_FILE=""
SSH_LINES=""
[[ "$SSH_HARDEN_ROOT" == "true" ]]  && SSH_LINES+="PermitRootLogin no\n"
[[ "$SSH_HARDEN_AGENT" == "true" ]] && SSH_LINES+="AllowAgentForwarding no\n"
[[ "$SSH_PORT" != "22" ]]           && SSH_LINES+="Port ${SSH_PORT}\n"
if [[ -n "$SSH_LINES" ]]; then
    SSH_CONTENT=$(echo -e "$SSH_LINES")
    SSH_HARDENING_FILE=$(cat <<SSHEOF

    - path: /etc/ssh/sshd_config.d/50-hardening.conf
      mode: 0600
      overwrite: true
      contents:
        inline: |
          # Generated by fcos-installer
$(echo "$SSH_CONTENT" | sed 's/^/          /')
SSHEOF
)
fi

# --- NetworkManager (static IP) ---
NM_KEYFILE=""
if [[ "$USE_STATIC" == "true" ]]; then
    NM_DNS=$(echo "$DNS_SERVERS" | tr ',' ';')
    NM_KEYFILE=$(cat <<NMEOF

    - path: /etc/NetworkManager/system-connections/${NET_IFACE}-static.nmconnection
      mode: 0600
      contents:
        inline: |
          [connection]
          id=${NET_IFACE}-static
          type=ethernet
          interface-name=${NET_IFACE}
          autoconnect=true

          [ipv4]
          method=manual
          addresses=${STATIC_IP}
          gateway=${GATEWAY}
          dns=${NM_DNS}

          [ipv6]
          method=auto
NMEOF
)
fi

# --- User block ---
USER_BLOCK="    - name: ${USERNAME}"
if [[ ${#SSH_KEYS[@]} -gt 0 ]]; then
    USER_BLOCK+=$'\n'"      ssh_authorized_keys:"
    for key in "${SSH_KEYS[@]}"; do
        USER_BLOCK+=$'\n'"        - \"${key}\""
    done
fi
[[ "${SET_PASSWORD:-false}" == "true" ]] && \
    USER_BLOCK+=$'\n'"      password_hash: \"${PASSWORD_HASH}\""
USER_BLOCK+=$'\n'"      groups:"
USER_BLOCK+=$'\n'"        - wheel"
USER_BLOCK+=$'\n'"        - sudo"

# --- Zincati (auto-updates) ---
ZINCATI_UNIT="" ; ZINCATI_CONFIG=""
case "$UPDATE_MODE" in
    1) ;; # Fully automatic — default
    2)
        TOML_DAYS=$(echo "$UPDATE_DAY" | sed 's/,/", "/g; s/^/"/; s/$/"/')
        ZINCATI_CONFIG=$(cat <<ZCEOF

    - path: /etc/zincati/config.d/90-update-window.toml
      mode: 0644
      contents:
        inline: |
          [updates]
          strategy = "periodic"
          [[updates.periodic.window]]
          days = [${TOML_DAYS}]
          start_time = "${UPDATE_TIME}"
          length_minutes = ${UPDATE_LENGTH}
ZCEOF
) ;;
    3)
        ZINCATI_CONFIG=$(cat <<'ZCEOF'

    - path: /etc/zincati/config.d/90-stage-only.toml
      mode: 0644
      contents:
        inline: |
          [updates]
          strategy = "periodic"
          # No maintenance window = updates are staged but never auto-rebooted.
          # Manual: rpm-ostree status && systemctl reboot
ZCEOF
) ;;
    4)
        ZINCATI_UNIT=$(cat <<'ZEOF'

    - name: zincati.service
      mask: true
ZEOF
) ;;
esac

# --- Podman socket ---
PODMAN_UNIT=""
[[ "$ENABLE_PODMAN" == "true" ]] && PODMAN_UNIT=$(cat <<'PEOF'

    - name: podman.socket
      enabled: true
PEOF
)

# --- Advanced: Kernel arguments ---
KARGS_BLOCK=""
if [[ -n "$KERNEL_ARGS_EXTRA" ]]; then
    KARGS_LINES=""
    IFS=' ' read -ra KARGS_ARRAY <<< "$KERNEL_ARGS_EXTRA"
    for karg in "${KARGS_ARRAY[@]}"; do
        KARGS_LINES+=$'\n'"    - \"${karg}\""
    done
    KARGS_BLOCK="kernel_arguments:"$'\n'"  should_exist:${KARGS_LINES}"
fi

# --- Advanced: /var partition ---
VAR_DISK_BLOCK="" ; VAR_FS_BLOCK=""
if [[ "$ENABLE_VAR_PARTITION" == "true" ]]; then
    # Root partition (4) must be resized to at least 16 GiB first,
    # then /var (5) gets the rest or a fixed size.
    ROOT_MIN_MIB=16384  # 16 GiB

    if [[ "$VAR_PARTITION_SIZE" == "0" ]]; then
        # /var gets all remaining space → set root to exactly 16 GiB
        VAR_DISK_BLOCK=$(cat <<VDEOF
  disks:
    - device: ${INSTALL_DISK}
      partitions:
        - label: root
          number: 4
          size_mib: ${ROOT_MIN_MIB}
          resize: true
        - label: var
          number: 5
          size_mib: 0
VDEOF
)
    else
        # /var has fixed size → root gets the rest (at least 16 GiB via resize)
        VAR_DISK_BLOCK=$(cat <<VDEOF
  disks:
    - device: ${INSTALL_DISK}
      partitions:
        - label: root
          number: 4
          size_mib: 0
          resize: true
        - label: var
          number: 5
          size_mib: ${VAR_PARTITION_SIZE}
VDEOF
)
    fi

    VAR_FS_BLOCK=$(cat <<'VFEOF'
  filesystems:
    - device: /dev/disk/by-partlabel/var
      format: xfs
      path: /var
      label: var
      with_mount_unit: true
VFEOF
)
fi

# --- Advanced: LUKS ---
LUKS_BLOCK=""
LUKS_POST_INSTALL=""
if [[ "$ENABLE_LUKS" == "true" ]]; then
    LUKS_BLOCK=$(cat <<'LEOF'
boot_device:
  luks:
    tpm2: true
LEOF
)
    # Passphrase will be added post-install via a firstboot service
    LUKS_POST_INSTALL=$(cat <<LPEOF

    - path: /usr/local/bin/luks-add-passphrase.sh
      mode: 0700
      contents:
        inline: |
          #!/bin/bash
          # Add LUKS passphrase as fallback for TPM2
          for LUKS_DEV in \$(blkid -t TYPE=crypto_LUKS -o device); do
            echo '${LUKS_PASSPHRASE}' | cryptsetup luksAddKey "\$LUKS_DEV" --key-file /dev/urandom --keyfile-size 1 || \
            echo '${LUKS_PASSPHRASE}' | cryptsetup luksAddKey "\$LUKS_DEV"
          done
          rm -f /usr/local/bin/luks-add-passphrase.sh
          rm -f /etc/systemd/system/luks-add-passphrase.service
          systemctl daemon-reload
LPEOF
)
    LUKS_POST_UNIT=$(cat <<'LUEOF'

    - name: luks-add-passphrase.service
      enabled: true
      contents: |
        [Unit]
        Description=Add LUKS passphrase fallback
        ConditionPathExists=/usr/local/bin/luks-add-passphrase.sh
        After=first-boot-complete.target

        [Service]
        Type=oneshot
        ExecStart=/usr/local/bin/luks-add-passphrase.sh
        RemainAfterExit=true

        [Install]
        WantedBy=multi-user.target
LUEOF
)
fi

# --- Advanced: Quadlets ---
QUADLET_FILES=""
if [[ ${#QUADLET_CONTAINERS[@]} -gt 0 ]]; then
    for img in "${QUADLET_CONTAINERS[@]}"; do
        img="$(echo "$img" | xargs)"
        CNAME=$(echo "$img" | sed 's|.*/||; s|:.*||')
        QUADLET_FILES+=$(cat <<QFEOF

    - path: /etc/containers/systemd/${CNAME}.container
      mode: 0644
      contents:
        inline: |
          [Unit]
          Description=Quadlet: ${CNAME}
          After=network-online.target
          [Container]
          Image=${img}
          AutoUpdate=registry
          [Service]
          Restart=always
          [Install]
          WantedBy=default.target
QFEOF
)
    done
fi

# ═══════════════════════════════════════════════
#  Assemble Butane config
# ═══════════════════════════════════════════════

cat > "$BUTANE_FILE" <<EOF
variant: fcos
version: 1.5.0

passwd:
  users:
${USER_BLOCK}
EOF

# Top-level blocks
[[ -n "$LUKS_BLOCK" ]]  && echo -e "\n${LUKS_BLOCK}" >> "$BUTANE_FILE"
[[ -n "$KARGS_BLOCK" ]] && echo -e "\n${KARGS_BLOCK}" >> "$BUTANE_FILE"

# Storage
echo -e "\nstorage:" >> "$BUTANE_FILE"
[[ -n "$VAR_DISK_BLOCK" ]] && echo "$VAR_DISK_BLOCK" >> "$BUTANE_FILE"
[[ -n "$VAR_FS_BLOCK" ]]   && echo "$VAR_FS_BLOCK"   >> "$BUTANE_FILE"

cat >> "$BUTANE_FILE" <<EOF
  files:
    - path: /etc/hostname
      mode: 0644
      overwrite: true
      contents:
        inline: ${HOSTNAME}

    - path: /etc/profile.d/fcos-info.sh
      mode: 0644
      contents:
        inline: |
          echo ""
          echo "  ┌──────────────────────────────────────┐"
          echo "  │  Fedora CoreOS — ${HOSTNAME}"
          echo "  │  Stream: ${STREAM}"
          echo "  │  Installed: $(date +%Y-%m-%d)"
          echo "  └──────────────────────────────────────┘"
          echo ""
EOF

# Optional files
for block in "$NM_KEYFILE" "$FIREWALL_FILES" "$ZINCATI_CONFIG" "$SSH_HARDENING_FILE" "$QUADLET_FILES" "${LUKS_POST_INSTALL:-}"; do
    [[ -n "$block" ]] && echo "$block" >> "$BUTANE_FILE"
done

# Timezone symlink
cat >> "$BUTANE_FILE" <<EOF

  links:
    - path: /etc/localtime
      overwrite: true
      target: /usr/share/zoneinfo/${TIMEZONE}
EOF

# systemd units
cat >> "$BUTANE_FILE" <<EOF

systemd:
  units:
    - name: serial-getty@ttyS0.service
      dropins:
        - name: autologin.conf
          contents: |
            [Service]
            ExecStart=
            ExecStart=-/usr/sbin/agetty --autologin ${USERNAME} -o '-p -f %u' %I \$TERM
EOF

for unit in "$FIREWALL_UNITS" "$ZINCATI_UNIT" "$PODMAN_UNIT" "${LUKS_POST_UNIT:-}"; do
    [[ -n "$unit" ]] && echo "$unit" >> "$BUTANE_FILE"
done

success "Butane config written: ${BUTANE_FILE}"

# ═════════════════════════════════════════════
#  10. Transpile Butane → Ignition
# ═════════════════════════════════════════════
info "Transpiling Butane → Ignition..."

if ! command -v butane &>/dev/null; then
    warn "'butane' not found. Attempting download..."
    ARCH=$(uname -m)
    BUTANE_URL="https://github.com/coreos/butane/releases/latest/download/butane-${ARCH}-unknown-linux-gnu"
    curl -sLo /usr/local/bin/butane "$BUTANE_URL" && chmod +x /usr/local/bin/butane \
        || error "Could not download 'butane'."
fi

butane --strict "$BUTANE_FILE" -o "$IGNITION_FILE" 2>&1 \
    || error "Butane transpilation failed! Check:\n  cat ${BUTANE_FILE}"

success "Ignition config generated: ${IGNITION_FILE}"

# ═════════════════════════════════════════════
#  11. Run coreos-installer
# ═════════════════════════════════════════════
info "Installing to ${INSTALL_DISK}..."
echo ""

if ! command -v coreos-installer &>/dev/null; then
    error "'coreos-installer' not found. Boot from a FCOS live system!"
fi

coreos-installer install \
    --ignition-file "$IGNITION_FILE" \
    "$INSTALL_DISK"

# ═════════════════════════════════════════════
#  12. Done
# ═════════════════════════════════════════════
echo ""
echo -e "${GREEN}╔══════════════════════════════════════════════════╗${NC}"
echo -e "${GREEN}║          Installation complete!                  ║${NC}"
echo -e "${GREEN}╠══════════════════════════════════════════════════╣${NC}"
echo -e "${GREEN}║                                                  ║${NC}"
echo -e "${GREEN}║  Butane:   /tmp/fcos-config.bu                   ║${NC}"
echo -e "${GREEN}║  Ignition: /tmp/fcos-config.ign                  ║${NC}"
echo -e "${GREEN}║                                                  ║${NC}"
echo -e "${GREEN}║  Remove the installation media and reboot:       ║${NC}"
echo -e "${GREEN}║    sudo systemctl reboot                         ║${NC}"
echo -e "${GREEN}║                                                  ║${NC}"
echo -e "${GREEN}╚══════════════════════════════════════════════════╝${NC}"
echo ""
echo -e "${CYAN}═══ Useful commands after reboot ═══${NC}"
echo ""
echo -e "  ${BOLD}Updates:${NC}"
echo -e "    rpm-ostree status                    # Deployment status"
echo -e "    rpm-ostree upgrade                   # Manually stage update"
echo -e "    rpm-ostree rollback                  # Roll back to previous"
echo -e "    systemctl status zincati             # Update agent status"
echo ""
echo -e "  ${BOLD}Configuration:${NC}"
echo -e "    /etc/zincati/config.d/*.toml         # Update strategy"
echo -e "    /etc/ssh/sshd_config.d/              # SSH hardening"
[[ "$FIREWALL_MODE" == "2" ]] && \
echo -e "    /etc/iptables/rules.v4               # Firewall rules"
[[ ${#QUADLET_CONTAINERS[@]} -gt 0 ]] && \
echo -e "    /etc/containers/systemd/             # Quadlet containers"
echo ""
if [[ "$SSH_PORT" != "22" ]]; then
echo -e "  ${BOLD}SSH connection:${NC}"
echo -e "    ssh -p ${SSH_PORT} ${USERNAME}@<ip>"
echo ""
fi

warn "The new system will generate fresh SSH host keys on first boot."
echo -e "  Clear the old entry from your client before connecting:"
echo -e "    ${CYAN}ssh-keygen -R <ip>${NC}"
echo ""

prompt_yn DO_REBOOT "Reboot now?" "n"
[[ "$DO_REBOOT" == "true" ]] && systemctl reboot
