#!/bin/bash
# SPDX-License-Identifier: MIT
# Set up the SSH receiver for mc-offsite on the backup host (Debian/Ubuntu). Run as root.
# Idempotent. It does not touch sshd's global settings, ports or any other user's keys.
#
#   setup-receiver.sh --pubkey-file mc-offsite.pub --from-ip SENDER_IP [--dir /var/backups/mc-offsite]
#                     [--daily-keep 3] [--weekly-keep 2] [--min-free-gb 6] [--max-total-gb 8]
# 3 daily and 2 weekly are the small-disk defaults. The sender's R2 default is 7 and 4.
#                     [--sshd-dropin]
#
# --sshd-dropin   also write /etc/ssh/sshd_config.d/02-mc-offsite.conf with
#                 "AllowUsers mcbackup@<from-ip>" for hosts whose sshd uses an AllowUsers
#                 allowlist (AllowUsers lines in separate files add up). It runs sshd -t
#                 and removes the file again if the test fails. It does NOT reload sshd;
#                 do that yourself with a revert net (see the README).
set -euo pipefail
[[ $(id -u) -eq 0 ]] || { echo "run as root" >&2; exit 1; }
HERE=$(dirname "$(readlink -f "$0")")
USER_NAME=mcbackup
HOME_DIR=/var/lib/mc-offsite
DIR=/var/backups/mc-offsite
PUBKEY_FILE=""; FROM_IP=""; DROPIN=0
DAILY_KEEP=""; WEEKLY_KEEP=""; MIN_FREE=""; MAX_TOTAL=""
while (($#)); do
    case "$1" in
        --pubkey-file) PUBKEY_FILE=$2; shift 2 ;;
        --from-ip) FROM_IP=$2; shift 2 ;;
        --dir) DIR=$2; shift 2 ;;
        --daily-keep) DAILY_KEEP=$2; shift 2 ;;
        --weekly-keep) WEEKLY_KEEP=$2; shift 2 ;;
        --min-free-gb) MIN_FREE=$2; shift 2 ;;
        --max-total-gb) MAX_TOTAL=$2; shift 2 ;;
        --sshd-dropin) DROPIN=1; shift ;;
        *) echo "unknown option $1" >&2; exit 2 ;;
    esac
done
[[ -r "${PUBKEY_FILE}" ]] || { echo "--pubkey-file is required" >&2; exit 2; }
[[ "${FROM_IP}" =~ ^[0-9a-fA-F:.]+$ ]] || { echo "--from-ip must be the sending host's IP" >&2; exit 2; }
key=$(grep -E '^ssh-ed25519 ' "${PUBKEY_FILE}" | head -1 | cut -d' ' -f1,2)
[[ -n "${key}" ]] || { echo "pubkey file must hold an ssh-ed25519 key" >&2; exit 2; }

# 1. Unprivileged user. Home is root-owned so the user cannot edit its own authorized_keys.
if ! id "${USER_NAME}" >/dev/null 2>&1; then
    useradd --system --home-dir "${HOME_DIR}" --no-create-home --shell /bin/bash \
        --comment "mc-offsite backup receiver" "${USER_NAME}"
fi
usermod -p '*' "${USER_NAME}"   # no password login; key login still works
install -d -m 0755 -o root -g root "${HOME_DIR}" "${HOME_DIR}/.ssh"
install -d -m 0700 -o "${USER_NAME}" -g "${USER_NAME}" "${DIR}"

# 2. Receiver and config.
install -m 0755 -o root -g root "${HERE}/mc-offsite-recv" /usr/local/sbin/mc-offsite-recv
conf=/etc/mc-offsite-recv.conf
if [[ ! -f "${conf}" ]]; then
    {
        echo "# Managed by setup-receiver.sh; see mc-offsite-recv.conf.example"
        echo "DIR=${DIR}"
        echo "DAILY_KEEP=${DAILY_KEEP:-3}"
        echo "WEEKLY_KEEP=${WEEKLY_KEEP:-2}"
        echo "MIN_FREE_GB=${MIN_FREE:-6}"
        echo "MAX_TOTAL_GB=${MAX_TOTAL:-8}"
    } > "${conf}"
    chmod 0644 "${conf}"
else
    echo "keeping existing ${conf}"
fi

# 3. Restricted key: forced command, no pty/forwarding/agent/X11, source IP pinned.
ak="${HOME_DIR}/.ssh/authorized_keys"
line="restrict,from=\"${FROM_IP}\",command=\"/usr/local/sbin/mc-offsite-recv\" ${key} mc-offsite"
touch "${ak}"
if ! grep -qF "${key}" "${ak}"; then
    echo "${line}" >> "${ak}"
fi
chown root:root "${ak}"; chmod 0644 "${ak}"

# 4. Optional AllowUsers drop-in.
if ((DROPIN)); then
    f=/etc/ssh/sshd_config.d/02-mc-offsite.conf
    cat > "${f}" <<DROP
# mc-offsite receiver login, pinned to the sending host.
# Rollback: delete this file, then: sshd -t && systemctl reload ssh
AllowUsers ${USER_NAME}@${FROM_IP}
DROP
    if ! sshd -t; then rm -f "${f}"; echo "sshd -t failed; drop-in removed" >&2; exit 1; fi
    echo "wrote ${f} (sshd NOT reloaded yet)"
fi
echo "receiver ready: user ${USER_NAME}, dir ${DIR}, key restricted to ${FROM_IP}"
echo "effective AllowUsers for ${USER_NAME}: $(sshd -T -C "user=${USER_NAME},host=x,addr=${FROM_IP}" 2>/dev/null | grep -i '^allowusers' | tr '\n' ' ' || true)"
