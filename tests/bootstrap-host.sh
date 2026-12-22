#!/usr/bin/env bash
# Lightweight checks for ops/bootstrap-host.sh: shell syntax, a dry run,
# and the rendered firewall. Nothing here talks to a host or changes /etc.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BOOTSTRAP="${ROOT_DIR}/ops/bootstrap-host.sh"
WORK_DIR=""

cleanup() {
    if [[ -n "$WORK_DIR" ]]; then
        rm -rf "$WORK_DIR"
    fi
}
trap cleanup EXIT

fail() {
    echo "bootstrap-host: $*" >&2
    exit 1
}

assert_grep() {
    local file="$1" pattern="$2"
    if ! grep -E -q "$pattern" "$file"; then
        fail "missing /${pattern}/ in ${file#"$ROOT_DIR"/}"
    fi
}

assert_not_grep() {
    local file="$1" pattern="$2"
    if grep -E -q "$pattern" "$file"; then
        fail "unexpected /${pattern}/ in ${file#"$ROOT_DIR"/}"
    fi
}

bash -n "$BOOTSTRAP"
bash -n "${ROOT_DIR}/tests/bootstrap-host.sh"

if command -v shellcheck >/dev/null 2>&1; then
    shellcheck -s bash "$BOOTSTRAP" "${ROOT_DIR}/tests/bootstrap-host.sh"
fi

"$BOOTSTRAP" --help >/dev/null

if "$BOOTSTRAP" --not-a-flag >/dev/null 2>&1; then
    fail "unknown option should fail"
fi

if "$BOOTSTRAP" >/dev/null 2>&1; then
    fail "a real run without root should fail"
fi
err="$(mktemp)"
if "$BOOTSTRAP" 2>"$err"; then
    rm -f "$err"
    fail "a real run without root should fail"
fi
if ! grep -q 'root' "$err"; then
    rm -f "$err"
    fail "non-root failure did not mention root"
fi
rm -f "$err"

if MC_SSH_PORT=0 "$BOOTSTRAP" --dry-run >/dev/null 2>&1; then
    fail "SSH port 0 should fail"
fi
if MC_BDS_PORT=0 "$BOOTSTRAP" --dry-run >/dev/null 2>&1; then
    fail "BDS port 0 should fail"
fi
if MC_BDS_UDP_START=19155 MC_BDS_UDP_END=19140 "$BOOTSTRAP" --dry-run >/dev/null 2>&1; then
    fail "a reversed BDS UDP range should fail"
fi
err="$(mktemp)"
if MC_SSH_PORT=08 "$BOOTSTRAP" --dry-run >/dev/null 2>"$err"; then
    rm -f "$err"
    fail "leading-zero SSH port 08 should fail"
fi
if ! grep -q 'SSH port is not valid: 08' "$err"; then
    cat "$err" >&2
    rm -f "$err"
    fail "leading-zero SSH port 08 did not produce clean validation error"
fi
rm -f "$err"
if MC_SSH_PORT=022 "$BOOTSTRAP" --dry-run >/dev/null 2>&1; then
    fail "leading-zero SSH port 022 should fail"
fi
if MC_FW_REVERT_AFTER=1s "$BOOTSTRAP" --dry-run >/dev/null 2>&1; then
    fail "a 1s revert window should fail"
fi
if MC_FW_REVERT_AFTER=soon "$BOOTSTRAP" --dry-run >/dev/null 2>&1; then
    fail "a bad revert span should fail"
fi

plan="$(MC_SSH_PORT=2222 MC_JAVA_PORT=25566 MC_BEDROCK_PORT=19136 "$BOOTSTRAP" --dry-run)"
for phrase in \
    "Dry run: nothing was changed" \
    "nftables fail2ban unattended-upgrades" \
    "Automatic-Reboot false" \
    "no automatic reboot" \
    "bantime.increment" \
    "maxretry 5" \
    "Login methods unchanged" \
    "90-hardening.conf" \
    "95-hardening-pass2.conf" \
    "harden-ssh-revert" \
    "Does not change the SSH port" \
    "01:20" \
    "mc-reboot-if-idle" \
    "03:30" \
    "policy drop" \
    "No flush ruleset" \
    "fw-revert" \
    "systemd-run --unit=fw-revert --on-active=5min" \
    "2222/tcp" \
    "25566/tcp" \
    "19136/udp" \
    "19136/tcp" \
    "19133/tcp" \
    "19133/udp" \
    "19140-19155/udp" \
    "Does not install Podman" \
    "RCON passwords"
do
    if ! grep -F -q -- "$phrase" <<<"$plan"; then
        fail "dry-run plan missing: ${phrase}"
    fi
done

# Config files stay free of login-method settings and secrets.
for file in \
    "${ROOT_DIR}/ops/ssh/50-hardening.conf" \
    "${ROOT_DIR}/ops/hardening/sshd-01-hardening-pass2.conf.in" \
    "${ROOT_DIR}/ops/fail2ban/50-bantime.conf" \
    "${ROOT_DIR}/ops/fail2ban/51-sshd.conf" \
    "${ROOT_DIR}/ops/firewall/nftables.conf" \
    "${ROOT_DIR}/ops/sysctl/90-hardening.conf" \
    "${ROOT_DIR}/ops/hardening/sysctl-hardening-extra.conf"
do
    assert_not_grep "$file" '^[[:space:]]*(PermitRootLogin|PasswordAuthentication|KbdInteractiveAuthentication|PubkeyAuthentication|AuthenticationMethods|ChallengeResponseAuthentication)[[:space:]]'
    assert_not_grep "$file" '^[[:space:]]*Port[[:space:]]'
done

assert_not_grep "${ROOT_DIR}/ops/ssh/50-hardening.conf" 'password fallback'
assert_grep "${ROOT_DIR}/ops/ssh/50-hardening.conf" 'only keys wins'

if grep -R -n -E '142\.11\.231\.78|BEGIN OPENSSH PRIVATE' "${ROOT_DIR}/ops"; then
    fail "ops tree contains a private key or the live host address"
fi
if grep -R -n -E '^[[:space:]]*(RCON_PASSWORD|R2_SECRET_ACCESS_KEY|R2_ACCESS_KEY_ID)=[^[:space:]#]' "${ROOT_DIR}/ops"; then
    fail "ops tree contains a credential value"
fi
if grep -R -n -E '([0-9]{1,3}\.){3}[0-9]{1,3}' "${ROOT_DIR}/ops" | grep -v '127\.0\.0\.1'; then
    fail "ops tree contains an IP address"
fi

assert_grep "${ROOT_DIR}/ops/ssh/50-hardening.conf" '^X11Forwarding no$'
assert_grep "${ROOT_DIR}/ops/ssh/50-hardening.conf" '^LoginGraceTime 30$'
assert_grep "${ROOT_DIR}/ops/ssh/50-hardening.conf" '^MaxAuthTries 4$'
assert_grep "${ROOT_DIR}/ops/ssh/50-hardening.conf" '^MaxStartups 10:30:60$'
assert_grep "${ROOT_DIR}/ops/ssh/50-hardening.conf" '^ClientAliveInterval 300$'
assert_grep "${ROOT_DIR}/ops/ssh/50-hardening.conf" '^ClientAliveCountMax 2$'

assert_grep "${ROOT_DIR}/ops/fail2ban/50-bantime.conf" '^bantime = 1h$'
assert_grep "${ROOT_DIR}/ops/fail2ban/50-bantime.conf" '^findtime = 10m$'
assert_grep "${ROOT_DIR}/ops/fail2ban/50-bantime.conf" '^bantime\.increment = true$'
assert_grep "${ROOT_DIR}/ops/fail2ban/50-bantime.conf" '^bantime\.maxtime = 1w$'
assert_grep "${ROOT_DIR}/ops/fail2ban/50-bantime.conf" '^maxretry = 5$'

assert_grep "${ROOT_DIR}/ops/fail2ban/51-sshd.conf" '^banaction = nftables$'
assert_grep "${ROOT_DIR}/ops/fail2ban/51-sshd.conf" '^backend = systemd$'
if ! grep -F -x -q 'journalmatch = _SYSTEMD_UNIT=ssh.service + _COMM=sshd' "${ROOT_DIR}/ops/fail2ban/51-sshd.conf"; then
    fail "51-sshd.conf is missing the ssh.service journalmatch"
fi
assert_grep "${ROOT_DIR}/ops/fail2ban/51-sshd.conf" '^enabled = true$'

assert_grep "${ROOT_DIR}/ops/sysctl/90-hardening.conf" '^net\.ipv4\.conf\.all\.send_redirects = 0$'
assert_grep "${ROOT_DIR}/ops/sysctl/90-hardening.conf" '^net\.ipv4\.conf\.all\.accept_redirects = 0$'
assert_grep "${ROOT_DIR}/ops/sysctl/90-hardening.conf" '^net\.ipv6\.conf\.all\.accept_redirects = 0$'
assert_grep "${ROOT_DIR}/ops/sysctl/90-hardening.conf" '^net\.ipv4\.tcp_syncookies = 1$'
assert_grep "${ROOT_DIR}/ops/sysctl/90-hardening.conf" '^kernel\.yama\.ptrace_scope = 1$'
assert_grep "${ROOT_DIR}/ops/sysctl/90-hardening.conf" '^net\.core\.bpf_jit_harden = 2$'

assert_grep "${ROOT_DIR}/ops/apt/20auto-upgrades" '^APT::Periodic::Update-Package-Lists "1";$'
assert_grep "${ROOT_DIR}/ops/apt/20auto-upgrades" '^APT::Periodic::Unattended-Upgrade "1";$'
assert_grep "${ROOT_DIR}/ops/apt/52unattended-upgrades-local" '^Unattended-Upgrade::Automatic-Reboot "false";$'
assert_grep "${ROOT_DIR}/ops/apt/mc-before-idle-reboot.conf" '^OnCalendar=$'
assert_grep "${ROOT_DIR}/ops/apt/mc-before-idle-reboot.conf" '^OnCalendar=\*-\*-\* 01:20:00 America/Los_Angeles$'
assert_grep "${ROOT_DIR}/ops/apt/mc-before-idle-reboot.conf" '^RandomizedDelaySec=5min$'
assert_grep "${ROOT_DIR}/ops/reboot/systemd/mc-reboot-if-idle.timer" '^OnCalendar=\*-\*-\* 02:15:00 America/Los_Angeles$'
assert_grep "${ROOT_DIR}/ops/reboot/systemd/mc-reboot-if-idle.timer" '^OnCalendar=\*-\*-\* 02:35:00 America/Los_Angeles$'
assert_grep "${ROOT_DIR}/ops/reboot/systemd/mc-reboot-if-idle.timer" '^OnCalendar=\*-\*-\* 02:55:00 America/Los_Angeles$'
assert_grep "${ROOT_DIR}/ops/reboot/systemd/mc-reboot-if-idle.timer" '^OnCalendar=\*-\*-\* 03:15:00 America/Los_Angeles$'
assert_not_grep "${ROOT_DIR}/ops/reboot/systemd/mc-reboot-if-idle.timer" '^OnCalendar=.*03:35'
assert_not_grep "${ROOT_DIR}/ops/reboot/systemd/mc-reboot-if-idle.timer" '^OnCalendar=.*02\.\.03'
assert_grep "${ROOT_DIR}/ops/reboot/systemd/mc-reboot-if-idle.timer" 'mc-before-idle-reboot.conf'
assert_not_grep "${ROOT_DIR}/ops/reboot/systemd/mc-reboot-if-idle.timer" 'after the nightly unattended'

assert_grep "${ROOT_DIR}/ops/firewall/nftables.conf" 'policy drop;'
assert_grep "${ROOT_DIR}/ops/firewall/nftables.conf" '^delete table inet filter$'
assert_grep "${ROOT_DIR}/ops/firewall/nftables.conf" '^[[:space:]]*tcp dport 22 accept$'
assert_grep "${ROOT_DIR}/ops/firewall/nftables.conf" '^[[:space:]]*tcp dport 25565 accept$'
assert_grep "${ROOT_DIR}/ops/firewall/nftables.conf" '^[[:space:]]*udp dport 19132 accept$'
assert_grep "${ROOT_DIR}/ops/firewall/nftables.conf" '^[[:space:]]*tcp dport 19132 accept$'
assert_grep "${ROOT_DIR}/ops/firewall/nftables.conf" '^[[:space:]]*tcp dport 19133 accept$'
assert_grep "${ROOT_DIR}/ops/firewall/nftables.conf" '^[[:space:]]*udp dport 19133 accept$'
assert_grep "${ROOT_DIR}/ops/firewall/nftables.conf" '^[[:space:]]*udp dport 19140-19155 accept$'
assert_not_grep "${ROOT_DIR}/ops/firewall/nftables.conf" '^[[:space:]]*flush[[:space:]]+ruleset'

# The script must not restart nftables.service: ExecStop flushes every table.
assert_not_grep "$BOOTSTRAP" 'systemctl (restart|stop) nftables'

WORK_DIR="$(mktemp -d)"
(
    # shellcheck disable=SC1090
    source "$BOOTSTRAP"
    render_nftables "${WORK_DIR}/default.nft" 22 25565 19132
    render_nftables "${WORK_DIR}/custom.nft" 2222 25566 19136 19137 19160 19161
    printf 'banaction = nftables\nbanaction_allports = nftables[type=allports]\nbackend = systemd\njournalmatch = _SYSTEMD_UNIT=ssh.service + _COMM=sshd\nenabled = true\n' > "${WORK_DIR}/defaults-ok.conf"
    printf 'enabled = true\n' > "${WORK_DIR}/defaults-bad.conf"
    fail2ban_defaults_ok "${WORK_DIR}/defaults-ok.conf"
    if fail2ban_defaults_ok "${WORK_DIR}/defaults-bad.conf"; then
        echo "incomplete fail2ban defaults were accepted" >&2
        exit 1
    fi
    if fail2ban_defaults_ok "${WORK_DIR}/missing.conf"; then
        echo "missing fail2ban defaults were accepted" >&2
        exit 1
    fi
    for bad_line in \
        "permitrootlogin no" \
        "PasswordAuthentication=yes" \
        "PASSWORDAUTHENTICATION=no" \
        "  pubkeyauthentication = yes"
    do
        printf '%s\n' "$bad_line" > "${WORK_DIR}/bad-login.conf"
        if ! login_method_directive "${WORK_DIR}/bad-login.conf"; then
            echo "login_method_directive missed: ${bad_line}" >&2
            exit 1
        fi
    done
    write_revert_helper "${WORK_DIR}/revert.sh"
)

cmp -s "${ROOT_DIR}/ops/firewall/nftables.conf" "${WORK_DIR}/default.nft" ||
    fail "default firewall render is not the live nftables.conf"

assert_grep "${WORK_DIR}/custom.nft" '^[[:space:]]*tcp dport 2222 accept$'
assert_not_grep "${WORK_DIR}/custom.nft" '^[[:space:]]*tcp dport 22 accept$'
assert_grep "${WORK_DIR}/custom.nft" '^[[:space:]]*tcp dport 25566 accept$'
assert_not_grep "${WORK_DIR}/custom.nft" '^[[:space:]]*tcp dport 25565 accept$'
assert_grep "${WORK_DIR}/custom.nft" '^[[:space:]]*udp dport 19136 accept$'
assert_grep "${WORK_DIR}/custom.nft" '^[[:space:]]*tcp dport 19136 accept$'
assert_grep "${WORK_DIR}/custom.nft" '^[[:space:]]*tcp dport 19137 accept$'
assert_grep "${WORK_DIR}/custom.nft" '^[[:space:]]*udp dport 19137 accept$'
assert_grep "${WORK_DIR}/custom.nft" '^[[:space:]]*udp dport 19160-19161 accept$'
assert_not_grep "${WORK_DIR}/custom.nft" '^[[:space:]]*dport 19132 accept$'
assert_not_grep "${WORK_DIR}/custom.nft" '^[[:space:]]*dport 19133 accept$'
assert_not_grep "${WORK_DIR}/custom.nft" '^[[:space:]]*dport 19140-19155 accept$'
assert_grep "${WORK_DIR}/custom.nft" '^delete table inet filter$'
assert_not_grep "${WORK_DIR}/custom.nft" '^[[:space:]]*flush[[:space:]]+ruleset'

bash -n "${WORK_DIR}/revert.sh"
assert_grep "${WORK_DIR}/revert.sh" '/usr/sbin/nft -f'
assert_grep "${WORK_DIR}/revert.sh" 'delete table inet filter'
assert_not_grep "${WORK_DIR}/revert.sh" '^[[:space:]]*flush[[:space:]]+ruleset'
if command -v stat >/dev/null 2>&1; then
    if stat -c %a "${WORK_DIR}/revert.sh" >/dev/null 2>&1; then
        mode="$(stat -c %a "${WORK_DIR}/revert.sh")"
    else
        mode="$(stat -f %OLp "${WORK_DIR}/revert.sh")"
    fi
    [[ "$mode" == "700" ]] || fail "revert helper mode is ${mode}, expected 700"
fi

# nft -c checks syntax. It still opens a netlink socket, which needs
# CAP_NET_ADMIN. Root can do it directly; otherwise try passwordless sudo.
# A permission failure is skipped. A syntax error is not.
nft_check() {
    local file="$1" err
    err="$(mktemp)"
    if nft -c -f "$file" 2>"$err"; then
        rm -f "$err"
        return 0
    fi
    if grep -q -E 'Operation not permitted|cache initialization failed' "$err" &&
        sudo -n nft -c -f "$file" 2>"$err"; then
        rm -f "$err"
        return 0
    fi
    if grep -q -E 'Operation not permitted|cache initialization failed|a password is required' "$err"; then
        echo "skipping nft -c for ${file}: no permission to open netlink" >&2
        rm -f "$err"
        return 0
    fi
    cat "$err" >&2
    rm -f "$err"
    return 1
}

if command -v nft >/dev/null 2>&1; then
    nft_check "${WORK_DIR}/default.nft"
    nft_check "${WORK_DIR}/custom.nft"
fi

echo "Host bootstrap checks passed"
