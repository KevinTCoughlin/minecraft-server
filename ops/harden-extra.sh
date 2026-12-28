#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Hardening pass 2 for a Debian 13 game VPS. Idempotent: a file is installed
# only when its contents differ, and nothing is reloaded when nothing changed.
# It never restarts a game service, never reboots, and never changes login
# methods, the SSH port, or the firewall.
#
#   sudo ops/harden-extra.sh --dry-run --allow-users "root mc"
#   sudo ops/harden-extra.sh --allow-users "root mc"
#   # from a NEW ssh session, before the 5-minute revert fires:
#   sudo ops/harden-extra.sh --confirm-ssh --allow-users "root mc"
#
# ops/bootstrap-host.sh calls this script. The sshd drop-in uses the same
# revert-timer idea as the firewall: arm the timer, reload, confirm from a
# new session.
#
# Steps: sysctl drop-in, module blacklist, needrestart (list only) plus the
# reboot-flag apt hook, auditd with a small rule set, debsums and
# apt-show-versions, permission fixes, and an sshd drop-in (verbose logging,
# no sha1 MACs, optional AllowUsers) applied behind a revert timer.
#
# Env: HARDEN_SRC_DIR        where the staged files live (default ./hardening)
#      HARDEN_SYSCTL_NAME    sysctl file name (default 95-hardening-pass2.conf)
#      HARDEN_PRIVATE_FILES  extra files to chmod 600 when present (space list)
#      HARDEN_PRIVATE_DIRS   extra dirs to chmod 700 when present (space list)
#      HARDEN_REVERT_AFTER   revert window (default 5min, minimum 30s)
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC="${HARDEN_SRC_DIR:-${SCRIPT_DIR}/hardening}"
DRY_RUN=0
CONFIRM_SSH=0
SKIP_SSH=0
ALLOW_USERS=""
REVERT_AFTER="${HARDEN_REVERT_AFTER:-5min}"
SYSCTL_DEST="/etc/sysctl.d/${HARDEN_SYSCTL_NAME:-95-hardening-pass2.conf}"
SSHD_DEST=/etc/ssh/sshd_config.d/01-hardening-pass2.conf
REVERT_UNIT=harden-ssh-revert
TS="$(date -u +%Y%m%dT%H%M%SZ)"
BACKUP="/root/hardening-backup-extra-${TS}"

info() { printf '[info]  %s\n' "$*"; }
warn() { printf '[warn]  %s\n' "$*" >&2; }
die() { printf '[error] %s\n' "$*" >&2; exit 1; }

usage() {
    cat <<'EOF'
Usage: harden-extra.sh [options]

Hardening pass 2 for a Debian 13 game VPS. Run as root. --dry-run prints the
plan and changes nothing. Login methods, the SSH port, and the firewall are
not changed.

Options:
  --dry-run           Print what would be done; change nothing
  --confirm-ssh       Stop harden-ssh-revert.timer after a new SSH session
                      works, and only if the pass-2 drop-in matches
  --skip-ssh          Do not install the pass-2 sshd drop-in
  --allow-users LIST  Optional AllowUsers value, for example "root mc"
  --help              Show this help

The sshd drop-in is armed with a revert timer first (default 5 minutes).
Open a new SSH session, then re-run with --confirm-ssh. Repeat --allow-users
on that command when you set one, or the file will not match.
EOF
}

parse_args() {
    while (($#)); do
        case "$1" in
            --dry-run) DRY_RUN=1 ;;
            --confirm-ssh) CONFIRM_SSH=1 ;;
            --skip-ssh) SKIP_SSH=1 ;;
            --allow-users)
                shift
                [[ $# -gt 0 ]] || die "--allow-users needs a value"
                ALLOW_USERS="$1"
                ;;
            --help|-h) usage; exit 0 ;;
            *) die "Unknown option: $1 (see --help)" ;;
        esac
        shift
    done
}

validate_revert_after() {
    local spec="$1" n unit seconds
    [[ "$spec" =~ ^([1-9][0-9]*)(s|min|h)$ ]] || die "HARDEN_REVERT_AFTER must look like 5min, 30s, or 1h (got: ${spec})"
    n="${BASH_REMATCH[1]}"
    unit="${BASH_REMATCH[2]}"
    case "$unit" in
        s) seconds="$n" ;;
        min) seconds=$((n * 60)) ;;
        h) seconds=$((n * 3600)) ;;
        *) die "HARDEN_REVERT_AFTER must look like 5min, 30s, or 1h (got: ${spec})" ;;
    esac
    if ((seconds < 30)); then
        die "HARDEN_REVERT_AFTER is ${spec}, under 30s. That is too short to confirm a new SSH session."
    fi
}

run() { if ((DRY_RUN)); then info "would run: $*"; else "$@"; fi; }

backup() {
    ((DRY_RUN)) && return 0
    local p="$1"
    [[ -e "$p" ]] || return 0
    install -d -m 700 "${BACKUP}"
    cp -a --parents "$p" "${BACKUP}/"
}

# install_if_changed SRC DEST MODE -> returns 0 when it changed something
install_if_changed() {
    local src="$1" dest="$2" mode="$3"
    [[ -f "$src" ]] || die "Missing ${src}"
    if [[ -f "$dest" ]] && cmp -s "$src" "$dest"; then
        info "unchanged ${dest}"
        return 1
    fi
    if ((DRY_RUN)); then info "would install ${dest}"; return 0; fi
    backup "$dest"
    install -D -m "$mode" "$src" "$dest"
    info "installed ${dest}"
}

file_mode() {
    local p="$1" cur
    if cur="$(stat -c %a "$p" 2>/dev/null)"; then
        printf '%s\n' "$cur"
        return 0
    fi
    if cur="$(stat -f %OLp "$p" 2>/dev/null)"; then
        printf '%s\n' "$cur"
        return 0
    fi
    return 1
}

step_sysctl() {
    if install_if_changed "${SRC}/sysctl-hardening-extra.conf" "${SYSCTL_DEST}" 644; then
        run sysctl -q -p "${SYSCTL_DEST}" || warn "Some sysctls did not apply now; the file is in place for boot."
    fi
}

step_modprobe() {
    install_if_changed "${SRC}/modprobe-blacklist.conf" /etc/modprobe.d/hardening-pass2.conf 644 || true
}

step_packages() {
    install_if_changed "${SRC}/needrestart-list-only.conf" /etc/needrestart/conf.d/50-list-only.conf 644 || true
    install_if_changed "${SRC}/needrestart-reboot-flag" /usr/local/sbin/needrestart-reboot-flag 755 || true
    install_if_changed "${SRC}/apt-99zz-reboot-flag" /etc/apt/apt.conf.d/99zz-reboot-flag 644 || true
    local want=(auditd needrestart debsums apt-show-versions) missing=() p status
    for p in "${want[@]}"; do
        status="$(dpkg-query -W -f='${Status}' "$p" 2>/dev/null || true)"
        [[ "$status" == *"install ok installed"* ]] || missing+=("$p")
    done
    if ((${#missing[@]})); then
        if ((DRY_RUN)); then info "would apt-get install ${missing[*]}"; else
            DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=l NEEDRESTART_SUSPEND=1 \
                apt-get install -y -qq --no-install-recommends "${missing[@]}" >/dev/null
            info "installed packages: ${missing[*]}"
        fi
    else
        info "packages already installed"
    fi
}

render_audit_rules() {
    local p had_nullglob=0
    echo "## Managed by harden-extra.sh. Rollback: delete, then augenrules --load"
    for p in /etc/passwd /etc/shadow /etc/group /etc/gshadow; do echo "-w $p -p wa -k identity"; done
    for p in /etc/sudoers /etc/sudoers.d; do
        if [[ -e "$p" ]]; then echo "-w $p -p wa -k sudoers"; fi
    done
    echo "-w /etc/ssh/sshd_config -p wa -k sshd"
    if [[ -e /etc/ssh/sshd_config.d ]]; then
        echo "-w /etc/ssh/sshd_config.d -p wa -k sshd"
    fi
    if shopt -q nullglob; then
        had_nullglob=1
    fi
    shopt -s nullglob
    for p in /root/.ssh /home/*/.ssh; do
        if [[ -d "$p" ]]; then echo "-w $p -p wa -k ssh_keys"; fi
    done
    if [[ "$had_nullglob" -eq 0 ]]; then
        shopt -u nullglob
    fi
    for p in /etc/nftables.conf /etc/nftables.d; do
        if [[ -e "$p" ]]; then echo "-w $p -p wa -k firewall"; fi
    done
    for p in /etc/crontab /etc/cron.d /etc/systemd/system /etc/sysctl.d /etc/modprobe.d; do
        if [[ -e "$p" ]]; then echo "-w $p -p wa -k config"; fi
    done
    echo "-a always,exit -F arch=b64 -S init_module,finit_module,delete_module -k modules"
}

step_audit() {
    local tmp; tmp="$(mktemp)"
    render_audit_rules > "$tmp"
    if install_if_changed "$tmp" /etc/audit/rules.d/50-hardening-pass2.rules 640; then
        if ((DRY_RUN)); then info "would run augenrules --load"; else
            if [[ -f /etc/audit/auditd.conf ]]; then
                sed -i 's/^max_log_file = .*/max_log_file = 8/; s/^num_logs = .*/num_logs = 5/' /etc/audit/auditd.conf
            fi
            augenrules --load >/dev/null 2>&1 || warn "augenrules --load failed; check auditctl -l"
            systemctl enable --now auditd >/dev/null 2>&1 || warn "could not enable auditd"
        fi
    fi
    rm -f "$tmp"
}

fix_mode() {
    local mode="$1" p="$2" cur
    [[ -e "$p" ]] || return 0
    if ! cur="$(file_mode "$p")"; then
        if ((DRY_RUN)); then
            info "would chmod ${mode} ${p} (mode unreadable)"
            return 0
        fi
        warn "cannot read mode of ${p}"
        return 0
    fi
    [[ "$cur" == "$mode" ]] && return 0
    if ((DRY_RUN)); then info "would chmod ${mode} ${p} (now ${cur})"; return 0; fi
    install -d -m 700 "${BACKUP}"
    printf '%s %s\n' "$cur" "$p" >> "${BACKUP}/perms-before.txt"
    chmod "$mode" "$p"
    info "chmod ${mode} ${p} (was ${cur})"
}

step_perms() {
    local p
    fix_mode 600 /etc/crontab
    fix_mode 600 /etc/ssh/sshd_config
    fix_mode 750 /etc/sudoers.d
    fix_mode 700 /root
    fix_mode 700 /root/.ssh
    fix_mode 600 /root/.ssh/authorized_keys
    # Space-separated path lists from the environment.
    # shellcheck disable=SC2086
    for p in ${HARDEN_PRIVATE_FILES:-}; do fix_mode 600 "$p"; done
    # shellcheck disable=SC2086
    for p in ${HARDEN_PRIVATE_DIRS:-}; do fix_mode 700 "$p"; done
}

render_sshd() {
    if [[ -n "${ALLOW_USERS}" ]]; then
        sed "/^AllowUsers /s/__ALLOW_USERS__/${ALLOW_USERS}/" "${SRC}/sshd-01-hardening-pass2.conf.in"
    else
        grep -v '^AllowUsers ' "${SRC}/sshd-01-hardening-pass2.conf.in"
    fi
}

# Same directives ops/bootstrap-host.sh refuses. AllowUsers is not one of them.
reject_login_or_port() {
    local file="$1"
    if grep -E -i -q '^[[:space:]]*(PermitRootLogin|PasswordAuthentication|KbdInteractiveAuthentication|PubkeyAuthentication|AuthenticationMethods|ChallengeResponseAuthentication|PermitEmptyPasswords)([[:space:]]+|=)' "$file"; then
        die "refusing to install ${SSHD_DEST}: it changes SSH login methods"
    fi
    if grep -E -i -q '^[[:space:]]*Port([[:space:]]+|=)' "$file"; then
        die "refusing to install ${SSHD_DEST}: it changes the SSH port"
    fi
}

check_allow_users() {
    [[ -z "${ALLOW_USERS}" ]] && return 0
    [[ "${ALLOW_USERS}" =~ ^[a-z_][a-z0-9_-]*( [a-z_][a-z0-9_-]*)*$ ]] || die "--allow-users must be plain user names"
    local u me="${SUDO_USER:-root}" found=0 keyed=0
    # shellcheck disable=SC2086
    for u in ${ALLOW_USERS}; do
        id "$u" >/dev/null 2>&1 || die "AllowUsers: no such user ${u}"
        [[ "$u" == "$me" ]] && found=1
        local home; home="$(getent passwd "$u" | cut -d: -f6)"
        if [[ ! -r "${home}/.ssh/authorized_keys" && $EUID -ne 0 ]]; then keyed=1; fi
        [[ -s "${home}/.ssh/authorized_keys" ]] && keyed=1
    done
    ((found)) || die "AllowUsers must include the user running this (${me}), or you lock yourself out"
    ((keyed)) || die "No listed user has an authorized_keys file"
}

restore_sshd_dest() {
    local prev="${BACKUP}/ssh/sshd_config.d/${SSHD_DEST##*/}"
    if [[ -f "$prev" ]]; then
        cp -a "$prev" "${SSHD_DEST}"
    else
        rm -f "${SSHD_DEST}"
    fi
}

step_ssh() {
    ((SKIP_SSH)) && { info "sshd step skipped"; return 0; }
    check_allow_users
    local tmp; tmp="$(mktemp)"
    render_sshd > "$tmp"
    reject_login_or_port "$tmp"
    if [[ -f "${SSHD_DEST}" ]] && cmp -s "$tmp" "${SSHD_DEST}"; then
        rm -f "$tmp"
        info "unchanged ${SSHD_DEST}"
        if ((CONFIRM_SSH)); then
            if systemctl stop "${REVERT_UNIT}.timer" 2>/dev/null; then
                info "revert timer stopped"
            else
                info "no revert timer running"
            fi
        fi
        return 0
    fi
    if ((CONFIRM_SSH)); then
        rm -f "$tmp"
        die "--confirm-ssh: ${SSHD_DEST} does not match; not stopping the revert timer"
    fi
    if ((DRY_RUN)); then
        info "would install ${SSHD_DEST} behind a ${REVERT_AFTER} revert timer (${REVERT_UNIT})"
        cat "$tmp"
        rm -f "$tmp"
        return 0
    fi
    if systemctl is-active --quiet "${REVERT_UNIT}.timer"; then
        rm -f "$tmp"
        die "${REVERT_UNIT}.timer is still armed. Confirm or wait for it to fire before applying again."
    fi
    install -d -m 700 "${BACKUP}"
    cp -a /etc/ssh "${BACKUP}/ssh"
    # Arm the revert timer before touching sshd_config.d so a failed
    # systemd-run cannot leave an unconfirmed drop-in without a rollback net.
    if ! systemd-run --quiet --unit="${REVERT_UNIT}" --on-active="${REVERT_AFTER}" \
        --timer-property=AccuracySec=1s \
        /bin/sh -c "rm -rf /etc/ssh/sshd_config.d && cp -a '${BACKUP}/ssh/sshd_config.d' /etc/ssh/sshd_config.d && sshd -t && systemctl reload ssh"; then
        rm -f "$tmp"
        die "could not arm ${REVERT_UNIT}; ${SSHD_DEST} was not changed"
    fi
    install -m 600 "$tmp" "${SSHD_DEST}"; rm -f "$tmp"
    if ! sshd -t; then
        restore_sshd_dest
        systemctl stop "${REVERT_UNIT}.timer" 2>/dev/null || true
        die "sshd -t rejected the drop-in; restored and did not reload"
    fi
    if ! systemctl reload ssh; then
        restore_sshd_dest
        systemctl stop "${REVERT_UNIT}.timer" 2>/dev/null || true
        die "sshd reload failed; restored ${SSHD_DEST}"
    fi
    info "sshd reloaded. Open a NEW ssh session now, then run: $0 --confirm-ssh --allow-users \"${ALLOW_USERS}\""
    info "If you do nothing, ${REVERT_UNIT}.timer restores the old sshd_config.d in ${REVERT_AFTER}."
}

main() {
    parse_args "$@"
    validate_revert_after "$REVERT_AFTER"
    if ((CONFIRM_SSH)); then
        if ((DRY_RUN)); then
            info "would stop ${REVERT_UNIT}.timer if ${SSHD_DEST} matches this drop-in"
            exit 0
        fi
        [[ $EUID -eq 0 ]] || die "run as root"
        step_ssh
        exit 0
    fi
    ((DRY_RUN)) || [[ $EUID -eq 0 ]] || die "run as root (or use --dry-run)"
    step_sysctl
    step_modprobe
    step_packages
    step_audit
    step_perms
    step_ssh
    ((DRY_RUN)) || info "backups (if anything changed): ${BACKUP}"
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    main "$@"
fi
