#!/usr/bin/env bash
# Idempotent host bootstrap for the Debian VPS that runs this server.
# Reproduces the base hardening: packages, unattended-upgrades with no
# automatic reboot, fail2ban's sshd jail with growing bans,
# sshd_config.d/50-hardening.conf, sysctl, and the nftables default-drop
# firewall. Pass 2 (ops/harden-extra.sh) adds a later sysctl file, a module
# blacklist, needrestart in list-only mode, audit rules, and an sshd drop-in
# behind the same kind of revert timer as the firewall. Login methods, the
# SSH port, and firewall policy are not changed by that drop-in. Podman, the
# mc user, and Quadlet units are out of scope.
#
#   sudo ops/bootstrap-host.sh --dry-run
#   sudo ops/bootstrap-host.sh
#   # from a new SSH session, before the revert timer fires:
#   sudo ops/bootstrap-host.sh --confirm-firewall
#   sudo ops/bootstrap-host.sh --confirm-ssh
#
# See ops/README.md. Modeled on KevinTCoughlin/cs-server ops/bootstrap-vps.sh
# where the same idea applies (dry-run, re-runnable file installs, nftables
# that do not flush other tables).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

DRY_RUN=0
CONFIRM_FIREWALL=0
CONFIRM_SSH=0
SKIP_SSH=0
ALLOW_USERS=""
JAVA_PORT="${MC_JAVA_PORT:-25565}"
BEDROCK_PORT="${MC_BEDROCK_PORT:-19132}"
BDS_PORT="${MC_BDS_PORT:-19133}"
BDS_UDP_START="${MC_BDS_UDP_START:-19140}"
BDS_UDP_END="${MC_BDS_UDP_END:-19155}"
REVERT_AFTER="${MC_FW_REVERT_AFTER:-5min}"
SSH_PORT=22
# Minimum time to open a second SSH session before the firewall reverts.
REVERT_MIN_SECONDS=30

PACKAGES=(nftables fail2ban unattended-upgrades)

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

log_info() { echo -e "${GREEN}[INFO]${NC} $*"; }
log_warn() { echo -e "${YELLOW}[WARN]${NC} $*"; }
log_error() { echo -e "${RED}[ERROR]${NC} $*" >&2; exit 1; }

usage() {
    cat <<'EOF'
Usage: bootstrap-host.sh [options]

Reproduce the mc-dev base-host hardening on Debian. Run it as root from a
checkout of this repo. --dry-run prints the plan and changes nothing.

Options:
  --dry-run           Print what would be done; change nothing
  --confirm-firewall  Stop fw-revert.timer after a new SSH session works,
                      and only if /etc/nftables.conf matches this script
  --confirm-ssh       Stop harden-ssh-revert.timer after a new SSH session
                      works, and only if the pass-2 sshd drop-in matches
  --skip-ssh          Do not install the pass-2 sshd drop-in
  --allow-users LIST  Optional AllowUsers value for that drop-in.
                      Example: --allow-users "root mc"
  --help              Show this help

The firewall load is armed with a revert timer first (default 5 minutes):
  systemd-run --unit=fw-revert --on-active=5min /root/mc-host-fw-revert.sh
Open a new SSH session, then stop that timer. Closing the session that ran
this script is not confirmation: established connections stay up even when
new ones are dropped.

The pass-2 sshd drop-in (ops/harden-extra.sh) uses the same idea: arm
harden-ssh-revert, reload sshd, and confirm from a new session with
--confirm-ssh. Repeat --allow-users on that command when you set one.
That drop-in does not change login methods, the SSH port, or firewall rules.

This script does not change PermitRootLogin, PasswordAuthentication, or any
other login method, and it refuses to install a hardening file that sets
them. sshd keeps the first value it reads. An earlier drop-in that allows
only keys wins over a later provider file that still allows passwords.
It does not install Podman or write RCON passwords.

Environment:
  MC_SSH_PORT         SSH port to allow (default: the port sshd is using, else 22)
  MC_JAVA_PORT        Minecraft Java port (default: 25565/tcp)
  MC_BEDROCK_PORT     Bedrock/Geyser port (default: 19132/tcp and 19132/udp)
  MC_BDS_PORT         Bedrock Dedicated Server sidecar port (default: 19133/tcp and 19133/udp)
  MC_BDS_UDP_START    First NetherNet gameplay UDP port (default: 19140)
  MC_BDS_UDP_END      Last NetherNet gameplay UDP port (default: 19155)
  MC_FW_REVERT_AFTER  systemd time span for the revert timer (default: 5min;
                      minimum 30s). Examples: 30s, 5min, 1h
EOF
}

parse_args() {
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --dry-run)
                DRY_RUN=1
                ;;
            --confirm-firewall)
                CONFIRM_FIREWALL=1
                ;;
            --confirm-ssh)
                CONFIRM_SSH=1
                ;;
            --skip-ssh)
                SKIP_SSH=1
                ;;
            --allow-users)
                shift
                [[ $# -gt 0 ]] || log_error "--allow-users needs a value"
                ALLOW_USERS="$1"
                ;;
            --help|-h)
                usage
                exit 0
                ;;
            *)
                log_error "Unknown option: $1 (see --help)"
                ;;
        esac
        shift
    done
}

valid_port() {
    [[ "$1" =~ ^[1-9][0-9]*$ ]] || return 1
    (( 10#$1 >= 1 && 10#$1 <= 65535 ))
}

valid_revert_after() {
    [[ "$1" =~ ^([1-9][0-9]*)(s|min|h)$ ]]
}

# Seconds for MC_FW_REVERT_AFTER. Call only after valid_revert_after.
revert_seconds() {
    local spec="$1" n unit
    [[ "$spec" =~ ^([1-9][0-9]*)(s|min|h)$ ]] || return 1
    n="${BASH_REMATCH[1]}"
    unit="${BASH_REMATCH[2]}"
    case "$unit" in
        s) printf '%s\n' "$n" ;;
        min) printf '%s\n' $((n * 60)) ;;
        h) printf '%s\n' $((n * 3600)) ;;
        *) return 1 ;;
    esac
}

load_os() {
    local release="${MC_OS_RELEASE:-/etc/os-release}"
    ID=""
    VERSION_ID=""
    if [[ -f "$release" ]]; then
        # shellcheck disable=SC1090
        source "$release"
    fi
}

check_os() {
    if [[ "${ID:-}" == "debian" ]]; then
        if [[ "${VERSION_ID:-}" != "13" ]]; then
            log_warn "mc-dev is Debian 13. This host is Debian ${VERSION_ID:-unknown}. Continuing."
        fi
        return 0
    fi
    if [[ "$DRY_RUN" == "1" ]]; then
        log_warn "A real run requires Debian. This host is ${ID:-unknown}."
        return 0
    fi
    log_error "This bootstrap supports Debian (mc-dev is Debian 13). This host is ${ID:-unknown}."
}

detect_ssh_port() {
    local sshd_bin="" line=""
    if [[ -n "${MC_SSH_PORT:-}" ]]; then
        SSH_PORT="${MC_SSH_PORT}"
        return 0
    fi
    SSH_PORT=22
    sshd_bin="$(command -v sshd 2>/dev/null || true)"
    if [[ -z "$sshd_bin" && -x /usr/sbin/sshd ]]; then
        sshd_bin=/usr/sbin/sshd
    fi
    if [[ -n "$sshd_bin" ]]; then
        line="$("$sshd_bin" -T 2>/dev/null | awk '$1 == "port" { print $2; exit }' || true)"
        if [[ "$line" =~ ^[0-9]+$ ]]; then
            SSH_PORT="$line"
        fi
    fi
}

validate_options() {
    local seconds
    valid_port "$SSH_PORT" || log_error "SSH port is not valid: ${SSH_PORT}"
    valid_port "$JAVA_PORT" || log_error "Minecraft Java port is not valid: ${JAVA_PORT}"
    valid_port "$BEDROCK_PORT" || log_error "Bedrock port is not valid: ${BEDROCK_PORT}"
    valid_port "$BDS_PORT" || log_error "Bedrock Dedicated Server port is not valid: ${BDS_PORT}"
    valid_port "$BDS_UDP_START" || log_error "BDS UDP start port is not valid: ${BDS_UDP_START}"
    valid_port "$BDS_UDP_END" || log_error "BDS UDP end port is not valid: ${BDS_UDP_END}"
    if [[ "$BDS_UDP_START" -gt "$BDS_UDP_END" ]]; then
        log_error "BDS UDP range start ${BDS_UDP_START} is after end ${BDS_UDP_END}"
    fi
    valid_revert_after "$REVERT_AFTER" || log_error "MC_FW_REVERT_AFTER must look like 5min, 30s, or 1h (got: ${REVERT_AFTER})"
    seconds="$(revert_seconds "$REVERT_AFTER")"
    if [[ "$seconds" -lt "$REVERT_MIN_SECONDS" ]]; then
        log_error "MC_FW_REVERT_AFTER is ${REVERT_AFTER}, under ${REVERT_MIN_SECONDS}s. That is too short to confirm a new SSH session."
    fi
}

require_root() {
    if [[ "$(id -u)" -ne 0 ]]; then
        log_error "Run this bootstrap as root. A dry run does not need root."
    fi
}

ops_path() {
    printf '%s/%s\n' "$SCRIPT_DIR" "$1"
}

# True when a drop-in would change how users authenticate.
login_method_directive() {
    local file="$1"
    grep -E -i -q '^[[:space:]]*(PermitRootLogin|PasswordAuthentication|KbdInteractiveAuthentication|PubkeyAuthentication|AuthenticationMethods|ChallengeResponseAuthentication|PermitEmptyPasswords)([[:space:]]+|=)' "$file"
}

install_if_changed() {
    local src="$1" dest="$2" mode="$3"
    if [[ ! -f "$src" ]]; then
        log_error "Missing source file ${src}"
    fi
    if [[ -f "$dest" ]] && cmp -s "$src" "$dest"; then
        log_info "unchanged ${dest}"
        return 0
    fi
    if [[ "$DRY_RUN" == "1" ]]; then
        log_info "would install ${dest}"
        return 0
    fi
    install -d -m 755 "$(dirname "$dest")"
    install -m "$mode" "$src" "$dest"
    log_info "installed ${dest}"
}

apt_install_packages() {
    local pkg missing=0
    if [[ "$DRY_RUN" == "1" ]]; then
        log_info "would apt-get install ${PACKAGES[*]}"
        return 0
    fi
    if ! DEBIAN_FRONTEND=noninteractive apt-get update; then
        log_warn "apt-get update failed"
    fi
    for pkg in "${PACKAGES[@]}"; do
        if ! dpkg -s "$pkg" >/dev/null 2>&1; then
            missing=1
        fi
    done
    if ! DEBIAN_FRONTEND=noninteractive apt-get install -y "${PACKAGES[@]}"; then
        if [[ "$missing" -eq 1 ]]; then
            log_error "Installing ${PACKAGES[*]} failed"
        fi
        log_warn "apt-get install failed. Continuing because ${PACKAGES[*]} are already installed."
    fi
    for pkg in "${PACKAGES[@]}"; do
        if ! dpkg -s "$pkg" >/dev/null 2>&1; then
            log_error "Package ${pkg} is not installed"
        fi
    done
    log_info "Packages installed: ${PACKAGES[*]}"
}

configure_upgrades() {
    local drop_src drop_dest drop_changed=0
    install_if_changed "$(ops_path apt/20auto-upgrades)" /etc/apt/apt.conf.d/20auto-upgrades 644
    install_if_changed "$(ops_path apt/52unattended-upgrades-local)" /etc/apt/apt.conf.d/52unattended-upgrades-local 644
    # Stock apt-daily-upgrade is ~06:00 plus up to an hour, after the
    # 02:15 idle-reboot window. Pin it to 01:20 PT so a kernel update can
    # reboot the same night, still clear of backup, offsite, and updaters.
    drop_src="$(ops_path apt/mc-before-idle-reboot.conf)"
    drop_dest=/etc/systemd/system/apt-daily-upgrade.timer.d/mc-before-idle-reboot.conf
    if [[ ! -f "$drop_dest" ]] || ! cmp -s "$drop_src" "$drop_dest"; then
        drop_changed=1
    fi
    install_if_changed "$drop_src" "$drop_dest" 644
    if [[ "$DRY_RUN" == "1" ]]; then
        log_info "would enable apt-daily.timer and apt-daily-upgrade.timer (no automatic reboot)"
        log_info "would pin apt-daily-upgrade.timer to 01:20 America/Los_Angeles"
        return 0
    fi
    if systemctl cat apt-daily.timer >/dev/null 2>&1; then
        systemctl enable --now apt-daily.timer
    fi
    if systemctl cat apt-daily-upgrade.timer >/dev/null 2>&1; then
        systemctl daemon-reload
        systemctl enable --now apt-daily-upgrade.timer
        if [[ "$drop_changed" -eq 1 ]]; then
            systemctl restart apt-daily-upgrade.timer ||
                log_warn "Could not restart apt-daily-upgrade.timer. The 01:20 PT pin is installed and applies on the next daemon-reload."
        fi
    else
        log_warn "apt-daily-upgrade.timer is not installed. The 01:20 PT pin is on disk for when the unit appears."
    fi
    log_info "Unattended upgrades install packages and do not reboot"
}

# Debian 13's jail.d/defaults-debian.conf already sets these. A later file
# repeats them only when the packaged file does not.
fail2ban_defaults_ok() {
    local defaults="$1" needle
    [[ -f "$defaults" ]] || return 1
    for needle in \
        "banaction = nftables" \
        "banaction_allports = nftables[type=allports]" \
        "backend = systemd" \
        "journalmatch = _SYSTEMD_UNIT=ssh.service + _COMM=sshd" \
        "enabled = true"
    do
        if ! grep -F -x -q -- "$needle" "$defaults"; then
            return 1
        fi
    done
}

configure_fail2ban() {
    local src dest defaults fallback changed=0
    src="$(ops_path fail2ban/50-bantime.conf)"
    dest=/etc/fail2ban/jail.d/50-bantime.conf
    defaults=/etc/fail2ban/jail.d/defaults-debian.conf
    fallback=/etc/fail2ban/jail.d/51-sshd.conf
    if [[ "$DRY_RUN" == "1" ]]; then
        log_info "would install ${dest} (bantime 1h, findtime 10m, bantime.increment, maxtime 1w, maxretry 5)"
        log_info "would keep Debian's sshd jail (nftables banaction, systemd backend) when defaults-debian.conf already matches"
        return 0
    fi
    if [[ ! -f "$dest" ]] || ! cmp -s "$src" "$dest"; then
        install -d -m 755 "$(dirname "$dest")"
        install -m 644 "$src" "$dest"
        log_info "installed ${dest}"
        changed=1
    else
        log_info "unchanged ${dest}"
    fi
    if fail2ban_defaults_ok "$defaults"; then
        if [[ -f "$fallback" ]]; then
            rm -f "$fallback"
            log_info "Removed ${fallback}; Debian's defaults-debian.conf already sets the sshd jail"
            changed=1
        else
            log_info "fail2ban sshd jail matches Debian's defaults-debian.conf (nftables banaction, systemd backend)"
        fi
    else
        log_warn "Debian's defaults-debian.conf is missing the mc-dev sshd jail settings. Installing ${fallback}."
        src="$(ops_path fail2ban/51-sshd.conf)"
        if [[ ! -f "$fallback" ]] || ! cmp -s "$src" "$fallback"; then
            install -d -m 755 "$(dirname "$fallback")"
            install -m 644 "$src" "$fallback"
            log_info "installed ${fallback}"
            changed=1
        fi
    fi
    systemctl enable --now fail2ban.service
    if [[ "$changed" -eq 1 ]]; then
        systemctl reload fail2ban.service || systemctl restart fail2ban.service
    fi
    log_info "fail2ban sshd jail is on (growing bans, maxretry 5)"
}

sshd_bin() {
    local bin=""
    bin="$(command -v sshd 2>/dev/null || true)"
    if [[ -z "$bin" && -x /usr/sbin/sshd ]]; then
        bin=/usr/sbin/sshd
    fi
    printf '%s\n' "$bin"
}

reload_sshd() {
    # Reload, never restart: a restart drops the session that is applying this.
    if systemctl cat ssh.service >/dev/null 2>&1; then
        systemctl reload ssh.service && return 0
        return 1
    fi
    if systemctl cat sshd.service >/dev/null 2>&1; then
        systemctl reload sshd.service && return 0
        return 1
    fi
    log_warn "No ssh service unit. The drop-in applies the next time sshd starts."
    return 0
}

restore_ssh_file() {
    local dest="$1" backup="$2" had="$3"
    if [[ "$had" -eq 1 ]]; then
        install -m 644 "$backup" "$dest"
    else
        rm -f "$dest"
    fi
}

install_ssh_hardening() {
    local src dest backup bin had_backup=0
    src="$(ops_path ssh/50-hardening.conf)"
    dest=/etc/ssh/sshd_config.d/50-hardening.conf
    if login_method_directive "$src"; then
        log_error "Refusing to install ${src}: it changes SSH login methods."
    fi
    if [[ "$DRY_RUN" == "1" ]]; then
        log_info "would install ${dest} and reload sshd if it changed. Login methods unchanged."
        return 0
    fi
    if [[ -f "$dest" ]] && cmp -s "$src" "$dest"; then
        log_info "unchanged ${dest}"
        return 0
    fi
    backup="$(mktemp)"
    if [[ -f "$dest" ]]; then
        cp -a "$dest" "$backup"
        had_backup=1
    fi
    install -d -m 755 "$(dirname "$dest")"
    install -m 644 "$src" "$dest"
    bin="$(sshd_bin)"
    if [[ -z "$bin" ]]; then
        rm -f "$backup"
        log_warn "sshd is not installed. ${dest} is in place for the next sshd install. Login methods unchanged."
        return 0
    fi
    if ! "$bin" -t; then
        restore_ssh_file "$dest" "$backup" "$had_backup"
        rm -f "$backup"
        log_error "sshd -t rejected ${dest}. Restored the previous file and did not reload."
    fi
    if ! reload_sshd; then
        restore_ssh_file "$dest" "$backup" "$had_backup"
        reload_sshd || log_warn "Could not reload sshd after restoring the previous drop-in."
        rm -f "$backup"
        log_error "sshd reload failed. Restored the previous drop-in and did not leave the new file in place."
    fi
    rm -f "$backup"
    log_info "Installed ${dest} and reloaded sshd. Login methods unchanged."
}

configure_sysctl() {
    local dest=/etc/sysctl.d/90-hardening.conf
    install_if_changed "$(ops_path sysctl/90-hardening.conf)" "$dest" 644
    if [[ "$DRY_RUN" == "1" ]]; then
        log_info "would apply sysctl -p ${dest}"
        return 0
    fi
    if sysctl -p "$dest"; then
        log_info "Applied ${dest}"
    else
        log_warn "Could not apply every sysctl in ${dest}. The file is installed for the next boot."
    fi
}

# Write the firewall file this host should load. Default ports reproduce
# ops/firewall/nftables.conf byte for byte (the live mc-dev file, including
# its comment). Geyser stays on 19132. The Bedrock Dedicated Server sidecar
# uses 19133 and UDP 19140-19155.
render_nftables() {
    local dest="$1" ssh_port="$2" java_port="$3" bedrock_port="$4"
    local bds_port="${5:-$BDS_PORT}" bds_udp_start="${6:-$BDS_UDP_START}" bds_udp_end="${7:-$BDS_UDP_END}"
    local src bds_udp_range
    src="$(ops_path firewall/nftables.conf)"
    valid_port "$ssh_port" || log_error "SSH port is not valid: ${ssh_port}"
    valid_port "$java_port" || log_error "Minecraft Java port is not valid: ${java_port}"
    valid_port "$bedrock_port" || log_error "Bedrock port is not valid: ${bedrock_port}"
    valid_port "$bds_port" || log_error "Bedrock Dedicated Server port is not valid: ${bds_port}"
    valid_port "$bds_udp_start" || log_error "BDS UDP start port is not valid: ${bds_udp_start}"
    valid_port "$bds_udp_end" || log_error "BDS UDP end port is not valid: ${bds_udp_end}"
    if [[ "$bds_udp_start" -gt "$bds_udp_end" ]]; then
        log_error "BDS UDP range start ${bds_udp_start} is after end ${bds_udp_end}"
    fi
    bds_udp_range="${bds_udp_start}-${bds_udp_end}"
    # Field checks select the rule. sub() replaces only that port and keeps
    # the leading tabs, so the default ports match the template exactly.
    awk \
        -v ssh_port="$ssh_port" \
        -v java_port="$java_port" \
        -v bedrock_port="$bedrock_port" \
        -v bds_port="$bds_port" \
        -v bds_udp_range="$bds_udp_range" '
        $1 == "tcp" && $2 == "dport" && $3 == "22" && $4 == "accept" {
            sub(/22/, ssh_port); print; next
        }
        $1 == "tcp" && $2 == "dport" && $3 == "25565" && $4 == "accept" {
            sub(/25565/, java_port); print; next
        }
        ($1 == "udp" || $1 == "tcp") && $2 == "dport" && $3 == "19132" && $4 == "accept" {
            sub(/19132/, bedrock_port); print; next
        }
        ($1 == "udp" || $1 == "tcp") && $2 == "dport" && $3 == "19133" && $4 == "accept" {
            sub(/19133/, bds_port); print; next
        }
        $1 == "udp" && $2 == "dport" && $3 == "19140-19155" && $4 == "accept" {
            sub(/19140-19155/, bds_udp_range); print; next
        }
        { print }
    ' "$src" > "$dest"
    if ! grep -E -q "^[[:space:]]*tcp dport ${ssh_port} accept$" "$dest"; then
        log_error "Rendered firewall is missing SSH port ${ssh_port}/tcp"
    fi
    if ! grep -E -q "^[[:space:]]*tcp dport ${java_port} accept$" "$dest"; then
        log_error "Rendered firewall is missing Minecraft Java port ${java_port}/tcp"
    fi
    if ! grep -E -q "^[[:space:]]*udp dport ${bedrock_port} accept$" "$dest"; then
        log_error "Rendered firewall is missing Bedrock UDP port ${bedrock_port}"
    fi
    if ! grep -E -q "^[[:space:]]*tcp dport ${bedrock_port} accept$" "$dest"; then
        log_error "Rendered firewall is missing Bedrock TCP port ${bedrock_port}"
    fi
    if ! grep -E -q "^[[:space:]]*tcp dport ${bds_port} accept$" "$dest"; then
        log_error "Rendered firewall is missing Bedrock Dedicated Server TCP port ${bds_port}"
    fi
    if ! grep -E -q "^[[:space:]]*udp dport ${bds_port} accept$" "$dest"; then
        log_error "Rendered firewall is missing Bedrock Dedicated Server UDP port ${bds_port}"
    fi
    if ! grep -E -q "^[[:space:]]*udp dport ${bds_udp_range} accept$" "$dest"; then
        log_error "Rendered firewall is missing Bedrock Dedicated Server UDP range ${bds_udp_range}"
    fi
    if ! grep -q '^delete table inet filter$' "$dest"; then
        log_error "Rendered firewall does not replace only table inet filter"
    fi
    if grep -E -q '^[[:space:]]*flush[[:space:]]+ruleset' "$dest"; then
        log_error "Rendered firewall flushes the ruleset and would remove the fail2ban table"
    fi
}

# The revert unit runs this. It puts the previous file back, then loads it.
# If that load fails, it removes only table inet filter (the one this
# bootstrap adds) and moves the rejected file aside. It never flushes the
# ruleset, so the fallback cannot wipe fail2ban.
write_revert_helper() {
    local dest="$1"
    cat > "$dest" <<'EOF'
#!/bin/bash
# Armed by ops/bootstrap-host.sh as systemd unit fw-revert.
set -uo pipefail
log=/root/mc-host-fw-revert.log
before=/root/mc-host-nftables-before.nft
{
    echo "revert start $(date -u +%Y-%m-%dT%H:%M:%SZ)"
    if [[ -f "$before" ]] && /usr/sbin/nft -f "$before"; then
        rm -f /etc/nftables.conf
        install -m 644 "$before" /etc/nftables.conf
        echo "restored previous rules and /etc/nftables.conf"
        exit 0
    fi
    echo "previous rules did not load; removing table inet filter"
    /usr/sbin/nft delete table inet filter || true
    if [[ -f /etc/nftables.conf ]]; then
        mv /etc/nftables.conf /root/mc-host-nftables-rejected.nft
    fi
    echo "table inet filter removed"
} >>"$log" 2>&1
EOF
    chmod 700 "$dest"
}

save_previous_nftables() {
    local before="$1" backup_dir="$2" stamp
    stamp="$(date -u +%Y%m%dT%H%M%SZ)"
    install -d -m 700 "$backup_dir"
    if [[ -f /etc/nftables.conf ]]; then
        cp -a /etc/nftables.conf "${backup_dir}/nftables.conf.${stamp}"
        cp -a /etc/nftables.conf "$before"
    else
        cat > "$before" <<'EOF'
#!/usr/sbin/nft -f
table inet filter
delete table inet filter
EOF
        cp -a "$before" "${backup_dir}/nftables.conf.${stamp}"
    fi
    chmod 600 "$before" "${backup_dir}/nftables.conf.${stamp}"
}

apply_firewall() {
    local rendered before helper backup_dir
    rendered="$(mktemp)"
    render_nftables "$rendered" "$SSH_PORT" "$JAVA_PORT" "$BEDROCK_PORT"
    if [[ "$DRY_RUN" == "1" ]]; then
        log_info "would arm fw-revert (${REVERT_AFTER}) and then nft -f the new /etc/nftables.conf"
        log_info "would allow ${SSH_PORT}/tcp, ${JAVA_PORT}/tcp, ${BEDROCK_PORT}/udp, ${BEDROCK_PORT}/tcp, ${BDS_PORT}/tcp, ${BDS_PORT}/udp, ${BDS_UDP_START}-${BDS_UDP_END}/udp (policy drop, no flush ruleset)"
        rm -f "$rendered"
        return 0
    fi
    if [[ ! -x /usr/sbin/nft ]]; then
        rm -f "$rendered"
        log_error "nft is not installed (package nftables)."
    fi
    # Check the syntax before arming a timer. nft -c does not change the ruleset.
    if ! /usr/sbin/nft -c -f "$rendered"; then
        rm -f "$rendered"
        log_error "nft -c rejected the new rules. Nothing was changed."
    fi
    if [[ -f /etc/nftables.conf ]] && cmp -s "$rendered" /etc/nftables.conf; then
        if /usr/sbin/nft list table inet filter >/dev/null 2>&1; then
            # Do not restart nftables.service: its ExecStop flushes every table,
            # including fail2ban. enable does not reload the rules.
            systemctl enable nftables.service ||
                log_warn "Could not enable nftables.service. The rules are already loaded."
            rm -f "$rendered"
            log_info "nftables rules already match. No revert timer armed."
            if systemctl is-active --quiet fw-revert.timer; then
                log_warn "fw-revert.timer is still armed. From a new SSH session: systemctl stop fw-revert.timer"
                log_warn "Or from that session: ${SCRIPT_DIR}/bootstrap-host.sh --confirm-firewall"
            fi
            return 0
        fi
        log_warn "Rules file matches, but table inet filter is not loaded. Loading it with a revert timer."
    fi
    if systemctl is-active --quiet fw-revert.timer; then
        rm -f "$rendered"
        log_error "fw-revert.timer is still armed and the rules would change. Wait for it to fire, or confirm the current rules from a new SSH session, before applying again."
    fi
    before=/root/mc-host-nftables-before.nft
    helper=/root/mc-host-fw-revert.sh
    backup_dir=/root/mc-host-backups
    save_previous_nftables "$before" "$backup_dir"
    if ! /usr/sbin/nft -c -f "$before"; then
        rm -f "$rendered"
        log_error "The saved revert rules fail nft -c. The new firewall was not loaded."
    fi
    write_revert_helper "$helper"
    if ! bash -n "$helper"; then
        rm -f "$rendered"
        log_error "The revert helper failed bash -n. The new firewall was not loaded."
    fi
    # Arm the timer before the new rules exist. A lost SSH session then comes back.
    if ! systemd-run \
        --unit=fw-revert \
        --description="Revert nftables if the new rules are not confirmed" \
        --timer-property=AccuracySec=1s \
        --on-active="${REVERT_AFTER}" \
        "$helper"; then
        rm -f "$rendered"
        log_error "Could not arm fw-revert. The new firewall was not loaded."
    fi
    if ! systemctl is-active --quiet fw-revert.timer; then
        rm -f "$rendered"
        log_error "fw-revert.timer is not active. The new firewall was not loaded."
    fi
    rm -f /etc/nftables.conf
    install -m 644 "$rendered" /etc/nftables.conf
    if ! /usr/sbin/nft -f /etc/nftables.conf; then
        log_warn "nft -f failed. Running the revert now."
        "$helper" || log_warn "Revert helper failed. Check /root/mc-host-fw-revert.log"
        systemctl stop fw-revert.timer || true
        rm -f "$rendered"
        log_error "The new rules failed to load. The previous rules were restored if the revert helper succeeded."
    fi
    systemctl enable nftables.service || log_warn "Could not enable nftables.service. The rules are loaded but may not return at boot."
    rm -f "$rendered"
    log_info "Firewall loaded (${SSH_PORT}/tcp, ${JAVA_PORT}/tcp, ${BEDROCK_PORT}/udp, ${BEDROCK_PORT}/tcp, ${BDS_PORT}/tcp, ${BDS_PORT}/udp, ${BDS_UDP_START}-${BDS_UDP_END}/udp). Previous rules: ${before}"
    log_warn "fw-revert.timer restores the previous rules in ${REVERT_AFTER} unless you stop it."
    log_warn "Open a NEW SSH session, then: systemctl stop fw-revert.timer"
    log_warn "Or from that new session: ${SCRIPT_DIR}/bootstrap-host.sh --confirm-firewall"
}

confirm_firewall() {
    local rendered
    rendered="$(mktemp)"
    render_nftables "$rendered" "$SSH_PORT" "$JAVA_PORT" "$BEDROCK_PORT"
    if [[ "$DRY_RUN" == "1" ]]; then
        log_info "would stop fw-revert.timer if /etc/nftables.conf matches this bootstrap"
        rm -f "$rendered"
        return 0
    fi
    if [[ ! -f /etc/nftables.conf ]] || ! cmp -s "$rendered" /etc/nftables.conf; then
        rm -f "$rendered"
        log_error "Installed /etc/nftables.conf does not match this bootstrap. Left fw-revert.timer alone."
    fi
    rm -f "$rendered"
    if systemctl is-active --quiet fw-revert.timer; then
        systemctl stop fw-revert.timer
        log_info "Stopped fw-revert.timer. The new firewall stays in place."
    else
        log_info "No fw-revert.timer is active. Installed nftables rules match this bootstrap."
    fi
}

print_plan() {
    log_info "Host bootstrap plan (mc-dev base hardening)"
    log_info "OS: ${ID:-unknown} ${VERSION_ID:-}"
    if [[ -n "${MC_SSH_PORT:-}" ]]; then
        log_info "SSH port: ${SSH_PORT} (MC_SSH_PORT)"
    else
        log_info "SSH port: ${SSH_PORT}"
    fi
    log_info "Packages: ${PACKAGES[*]}"
    log_info "Unattended upgrades: periodic update and upgrade, Automatic-Reboot false (no automatic reboot). apt-daily-upgrade.timer pinned to 01:20 America/Los_Angeles so it finishes before the idle-reboot window."
    log_info "fail2ban: sshd jail, growing bans (bantime 1h, findtime 10m, bantime.increment, maxtime 1w, maxretry 5), nftables banaction, systemd backend"
    log_info "SSH: install sshd_config.d/50-hardening.conf and reload sshd if it changed. Login methods unchanged."
    log_info "SSH pass 2: sshd_config.d/01-hardening-pass2.conf behind harden-ssh-revert (5min). Does not change the SSH port or firewall rules. Login methods unchanged."
    log_info "sysctl: /etc/sysctl.d/90-hardening.conf and /etc/sysctl.d/95-hardening-pass2.conf"
    log_info "Idle reboot: mc-reboot-if-idle.timer at 02:15-03:15 America/Los_Angeles, after the 01:20 upgrade pin and before mc-backup (03:30), mc-offsite (03:45), and the 04:05-07:55 updater window."
    log_info "Firewall: nftables inet filter, policy drop. Allow ${SSH_PORT}/tcp, ${JAVA_PORT}/tcp, ${BEDROCK_PORT}/udp, ${BEDROCK_PORT}/tcp, ${BDS_PORT}/tcp, ${BDS_PORT}/udp, ${BDS_UDP_START}-${BDS_UDP_END}/udp. No flush ruleset."
    log_info "Firewall apply: arm fw-revert for ${REVERT_AFTER} (systemd-run --unit=fw-revert --on-active=${REVERT_AFTER}) before nft -f."
    log_info "Confirm from a new SSH session: systemctl stop fw-revert.timer, or re-run with --confirm-firewall."
    log_info "Does not install Podman, the mc user, or Quadlet units."
    log_info "Does not read or write RCON passwords."
}

extra_hardening() {
    local -a cmd
    cmd=("$SCRIPT_DIR/harden-extra.sh")
    if [[ "$DRY_RUN" == "1" ]]; then
        cmd+=(--dry-run)
    fi
    if [[ "$CONFIRM_SSH" == "1" && "$DRY_RUN" != "1" ]]; then
        cmd+=(--confirm-ssh)
    elif [[ "$SKIP_SSH" == "1" ]]; then
        cmd+=(--skip-ssh)
    fi
    if [[ -n "$ALLOW_USERS" ]]; then
        cmd+=(--allow-users "$ALLOW_USERS")
    fi
    "${cmd[@]}"
}

install_idle_reboot() {
    local home unit_changed=0
    local service_dest=/etc/systemd/system/mc-reboot-if-idle.service
    local timer_dest=/etc/systemd/system/mc-reboot-if-idle.timer
    if [[ "$DRY_RUN" == "1" ]]; then
        log_info "would install /usr/local/sbin/mc-reboot-if-idle and /usr/local/sbin/as-mc"
        log_info "would install ~mc/.local/bin/mc-players, mc-bds-players, and mc-rcon when user mc exists"
        log_info "would enable mc-reboot-if-idle.timer"
        return 0
    fi
    install_if_changed "$(ops_path reboot/mc-reboot-if-idle)" /usr/local/sbin/mc-reboot-if-idle 755
    install_if_changed "$(ops_path reboot/as-mc)" /usr/local/sbin/as-mc 755
    if ! id mc >/dev/null 2>&1; then
        log_warn "user mc does not exist. Installed the sbin scripts. The idle-reboot timer stays disabled until that user exists."
        return 0
    fi
    home="$(getent passwd mc | cut -d: -f6)"
    if [[ -z "$home" || ! -d "$home" ]]; then
        log_warn "user mc has no home directory. The idle-reboot timer stays disabled."
        return 0
    fi
    install -d -m 755 -o mc -g mc "${home}/.local" "${home}/.local/bin"
    install -m 755 -o mc -g mc "$(ops_path reboot/mc-players)" "${home}/.local/bin/mc-players"
    install -m 755 -o mc -g mc "$(ops_path reboot/mc-bds-players)" "${home}/.local/bin/mc-bds-players"
    install -m 755 -o mc -g mc "$(ops_path reboot/mc-rcon)" "${home}/.local/bin/mc-rcon"
    log_info "installed ${home}/.local/bin/mc-players, mc-bds-players, and mc-rcon"
    if [[ ! -e "${home}/.config/minecraft-dev/rcon.env" ]]; then
        install -d -m 700 -o mc -g mc "${home}/.config/minecraft-dev"
        install -m 600 -o mc -g mc "$(ops_path reboot/rcon.env.example)" "${home}/.config/minecraft-dev/rcon.env.example"
        log_info "installed rcon.env.example. Copy it to rcon.env mode 0600. Do not commit that file."
    fi
    if [[ ! -f "$service_dest" ]] || ! cmp -s "$(ops_path reboot/systemd/mc-reboot-if-idle.service)" "$service_dest"; then
        unit_changed=1
    fi
    if [[ ! -f "$timer_dest" ]] || ! cmp -s "$(ops_path reboot/systemd/mc-reboot-if-idle.timer)" "$timer_dest"; then
        unit_changed=1
    fi
    install_if_changed "$(ops_path reboot/systemd/mc-reboot-if-idle.service)" "$service_dest" 644
    install_if_changed "$(ops_path reboot/systemd/mc-reboot-if-idle.timer)" "$timer_dest" 644
    if [[ "$unit_changed" -eq 1 ]] || ! systemctl is-enabled --quiet mc-reboot-if-idle.timer; then
        systemctl daemon-reload
        systemctl enable --now mc-reboot-if-idle.timer
        log_info "enabled mc-reboot-if-idle.timer"
    else
        log_info "mc-reboot-if-idle.timer already enabled"
    fi
}

main() {
    parse_args "$@"
    load_os
    detect_ssh_port
    validate_options
    if [[ "$DRY_RUN" == "1" ]]; then
        check_os
        print_plan
        if [[ "$CONFIRM_FIREWALL" == "1" ]]; then
            confirm_firewall
        fi
        if [[ "$CONFIRM_SSH" == "1" ]]; then
            log_info "would stop harden-ssh-revert.timer if the pass-2 sshd drop-in matches"
        fi
        extra_hardening
        install_idle_reboot
        log_info "Dry run: nothing was changed"
        exit 0
    fi
    require_root
    check_os
    if [[ "$CONFIRM_FIREWALL" == "1" || "$CONFIRM_SSH" == "1" ]]; then
        if [[ "$CONFIRM_FIREWALL" == "1" ]]; then
            confirm_firewall
        fi
        if [[ "$CONFIRM_SSH" == "1" ]]; then
            extra_hardening
        fi
        exit 0
    fi
    apt_install_packages
    configure_upgrades
    configure_fail2ban
    install_ssh_hardening
    configure_sysctl
    apply_firewall
    extra_hardening
    install_idle_reboot
    log_info "Host hardening bootstrap finished."
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    main "$@"
fi
