#!/usr/bin/env bash
# Checks for the host ops scripts: syntax, dry runs, and decision logic.
# Nothing here talks to a host, opens a firewall, or reboots the machine.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORK=""

cleanup() {
    if [[ -n "${LOCK_HOLDER:-}" ]]; then
        kill "$LOCK_HOLDER" 2>/dev/null || true
        wait "$LOCK_HOLDER" 2>/dev/null || true
    fi
    if [[ -n "$WORK" ]]; then
        rm -rf "$WORK"
    fi
}
trap cleanup EXIT

fail() {
    echo "ops-host: $*" >&2
    exit 1
}

bash_scripts() {
    local f
    while IFS= read -r f; do
        case "$f" in
            *.sh) printf '%s\n' "$f" ;;
            *)
                if head -n 1 "$f" | grep -q bash; then
                    printf '%s\n' "$f"
                fi
                ;;
        esac
    done < <(find "${ROOT_DIR}/ops" -type f | sort)
}

while IFS= read -r script; do
    bash -n "$script"
done < <(bash_scripts)

if command -v shellcheck >/dev/null 2>&1; then
    while IFS= read -r script; do
        shellcheck -s bash "$script"
    done < <(bash_scripts)
fi

WORK="$(mktemp -d)"
# A bug in mc-reboot-if-idle must not reboot this machine.
REBOOT_LOG="${WORK}/reboot.log"
cat > "${WORK}/no-reboot" <<'EOF'
#!/bin/bash
echo called >> "${REBOOT_LOG:?}"
exit 0
EOF
chmod 755 "${WORK}/no-reboot"

cat > "${WORK}/as-up" <<'EOF'
#!/bin/bash
if [[ "${1:-}" == "systemctl" ]]; then
    unit="${@: -1}"
    case "$unit" in
        minecraft-dev.service|minecraft-dad.service) exit 0 ;;
        *) exit 1 ;;
    esac
fi
exec "$@"
EOF
cat > "${WORK}/as-bds-up" <<'EOF'
#!/bin/bash
if [[ "${1:-}" == "systemctl" ]]; then
    unit="${@: -1}"
    case "$unit" in
        minecraft-bedrock.service) exit 0 ;;
        *) exit 1 ;;
    esac
fi
exec "$@"
EOF
cat > "${WORK}/as-down" <<'EOF'
#!/bin/bash
if [[ "${1:-}" == "systemctl" ]]; then
    exit 1
fi
exec "$@"
EOF
cat > "${WORK}/rcon-zero" <<'EOF'
#!/bin/bash
printf '%s\n' "There are 0 of a max of 20 players online:"
EOF
cat > "${WORK}/rcon-two" <<'EOF'
#!/bin/bash
printf '%s\n' "There are 2 of a max of 20 players online:"
EOF
cat > "${WORK}/rcon-bad" <<'EOF'
#!/bin/bash
printf '%s\n' "nope"
exit 1
EOF
cat > "${WORK}/who-empty" <<'EOF'
#!/bin/bash
exit 0
EOF
cat > "${WORK}/who-busy" <<'EOF'
#!/bin/bash
printf '%s\n' "someone"
EOF
cat > "${WORK}/bds-zero" <<'EOF'
#!/bin/bash
printf '%s\n' "humans=0"
EOF
cat > "${WORK}/bds-two" <<'EOF'
#!/bin/bash
printf '%s\n' "humans=2"
EOF
cat > "${WORK}/bds-bad" <<'EOF'
#!/bin/bash
printf '%s\n' "humans=unknown"
exit 1
EOF
chmod 755 "${WORK}/as-up" "${WORK}/as-bds-up" "${WORK}/as-down" "${WORK}/rcon-zero" \
    "${WORK}/rcon-two" "${WORK}/rcon-bad" "${WORK}/who-empty" "${WORK}/who-busy" \
    "${WORK}/bds-zero" "${WORK}/bds-two" "${WORK}/bds-bad"
PLAYERS="${ROOT_DIR}/ops/reboot/mc-players"

run_reboot() {
    REBOOT_LOG="$REBOOT_LOG" \
        MC_REBOOT_CMD="${WORK}/no-reboot" \
        MC_LOCK="${MC_LOCK:-${WORK}/no-such-dir/lock}" \
        MC_REBOOT_REQUIRED_FILE="${MC_REBOOT_REQUIRED_FILE:-${WORK}/no-such-flag}" \
        "$ROOT_DIR/ops/reboot/mc-reboot-if-idle" "$@"
}

out="$(run_reboot --dry-run)"
grep -q 'no reboot required' <<<"$out" || fail "missing reboot-required file should skip: ${out}"
[[ ! -s "$REBOOT_LOG" ]] || fail "reboot command ran when no reboot was required"

# --help/-h must print usage without rebooting, and unknown flags (like a
# --dryrun typo) must exit 2 instead of falling through to a real reboot.
for help_arg in --help -h; do
    rc=0
    out="$(MC_REBOOT_ASSUME_REQUIRED=1 MC_AS="${WORK}/as-down" MC_WHO_CMD="${WORK}/who-empty" \
        run_reboot "$help_arg" 2>&1)" || rc=$?
    [[ "$rc" -eq 0 ]] || fail "mc-reboot-if-idle ${help_arg} exited ${rc}: ${out}"
    grep -F -q 'mc-reboot-if-idle' <<<"$out" || fail "mc-reboot-if-idle ${help_arg} missing usage: ${out}"
    if grep -F -q 'set -euo pipefail' <<<"$out"; then
        fail "mc-reboot-if-idle ${help_arg} leaked script code into usage: ${out}"
    fi
    [[ ! -s "$REBOOT_LOG" ]] || fail "mc-reboot-if-idle ${help_arg} invoked the reboot command"
done
for bad_arg in --dryrun -n --bogus; do
    rc=0
    out="$(MC_REBOOT_ASSUME_REQUIRED=1 MC_AS="${WORK}/as-down" MC_WHO_CMD="${WORK}/who-empty" \
        run_reboot "$bad_arg" 2>&1)" || rc=$?
    [[ "$rc" -eq 2 ]] || fail "mc-reboot-if-idle ${bad_arg} exited ${rc} (expected 2): ${out}"
    grep -F -q 'unknown argument' <<<"$out" || fail "mc-reboot-if-idle ${bad_arg} missing error: ${out}"
    [[ ! -s "$REBOOT_LOG" ]] || fail "mc-reboot-if-idle ${bad_arg} invoked the reboot command"
done
rc=0
out="$(MC_REBOOT_ASSUME_REQUIRED=1 MC_AS="${WORK}/as-down" MC_WHO_CMD="${WORK}/who-empty" \
    run_reboot --dry-run --bogus 2>&1)" || rc=$?
[[ "$rc" -eq 2 ]] || fail "mc-reboot-if-idle --dry-run --bogus exited ${rc} (expected 2): ${out}"
[[ ! -s "$REBOOT_LOG" ]] || fail "mc-reboot-if-idle --dry-run --bogus invoked the reboot command"

out="$(MC_REBOOT_ASSUME_REQUIRED=1 MC_AS="${WORK}/as-down" MC_WHO_CMD="${WORK}/who-empty" \
    run_reboot --dry-run)"
grep -F -q 'would reboot (dry run)' <<<"$out" || fail "idle host should dry-run reboot: ${out}"
[[ ! -s "$REBOOT_LOG" ]] || fail "dry run invoked the reboot command"

out="$(MC_REBOOT_ASSUME_REQUIRED=1 MC_AS="${WORK}/as-up" MC_PLAYERS="$PLAYERS" \
    MC_RCON="${WORK}/rcon-two" MC_WHO_CMD="${WORK}/who-empty" run_reboot --dry-run)"
grep -F -q 'not rebooting' <<<"$out" || fail "online players should block reboot: ${out}"

out="$(MC_REBOOT_ASSUME_REQUIRED=1 MC_AS="${WORK}/as-up" MC_PLAYERS="$PLAYERS" \
    MC_RCON="${WORK}/rcon-bad" MC_WHO_CMD="${WORK}/who-empty" run_reboot --dry-run)"
grep -F -q 'player count unknown' <<<"$out" || fail "unknown player count should block reboot: ${out}"

# Malformed, empty, missing-prefix, or leading-zero (octal) stdout from mc-players
# must fail closed without rebooting or crashing.
cat > "${WORK}/players-custom" <<'EOF'
#!/bin/bash
printf '%s' "${FAKE_PLAYERS_OUT:-}"
EOF
chmod 755 "${WORK}/players-custom"
for bad_players in "" $'0\n' $'humans=unknown\n' $'humans=08\n'; do
    rc=0
    out="$(FAKE_PLAYERS_OUT="$bad_players" MC_REBOOT_ASSUME_REQUIRED=1 MC_AS="${WORK}/as-up" \
        MC_PLAYERS="${WORK}/players-custom" MC_WHO_CMD="${WORK}/who-empty" run_reboot 2>&1)" || rc=$?
    [[ "$rc" -eq 0 ]] || fail "mc-reboot-if-idle crashed (rc=${rc}) on '${bad_players}': ${out}"
    grep -F -q 'player count unknown' <<<"$out" || fail "malformed player output '${bad_players}' should block reboot: ${out}"
    [[ ! -s "$REBOOT_LOG" ]] || fail "reboot command ran for malformed player output '${bad_players}'"
done

out="$(MC_REBOOT_ASSUME_REQUIRED=1 MC_AS="${WORK}/as-down" MC_WHO_CMD="${WORK}/who-busy" \
    run_reboot --dry-run)"
grep -F -q 'interactive session' <<<"$out" || fail "a logged-in session should block reboot: ${out}"

out="$(MC_REBOOT_ASSUME_REQUIRED=1 MC_AS="${WORK}/as-up" MC_PLAYERS="$PLAYERS" \
    MC_RCON="${WORK}/rcon-zero" MC_WHO_CMD="${WORK}/who-empty" run_reboot)"
grep -F -q 'idle: rebooting' <<<"$out" || fail "idle required reboot should call the reboot command: ${out}"
grep -q 'called' "$REBOOT_LOG" || fail "reboot override was not invoked"
: > "$REBOOT_LOG"

out="$(MC_REBOOT_ASSUME_REQUIRED=1 MC_AS="${WORK}/as-bds-up" MC_BDS_PLAYERS="${WORK}/bds-two" \
    MC_WHO_CMD="${WORK}/who-empty" run_reboot --dry-run)"
grep -F -q 'minecraft-bedrock: 2 player(s) online; not rebooting' <<<"$out" \
    || fail "Bedrock sidecar players should block reboot: ${out}"

out="$(MC_REBOOT_ASSUME_REQUIRED=1 MC_AS="${WORK}/as-bds-up" MC_BDS_PLAYERS="${WORK}/bds-bad" \
    MC_WHO_CMD="${WORK}/who-empty" run_reboot --dry-run)"
grep -F -q 'minecraft-bedrock: player count unknown' <<<"$out" \
    || fail "unknown Bedrock player count should block reboot: ${out}"

out="$(MC_REBOOT_ASSUME_REQUIRED=1 MC_AS="${WORK}/as-bds-up" MC_BDS_PLAYERS="${WORK}/bds-zero" \
    MC_WHO_CMD="${WORK}/who-empty" run_reboot --dry-run)"
grep -F -q 'would reboot (dry run)' <<<"$out" \
    || fail "idle Bedrock sidecar should not block reboot: ${out}"

# Malformed, empty, missing-prefix, or leading-zero (octal) stdout from
# mc-bds-players must fail closed without rebooting or crashing.
for bad_bds_players in "" $'0\n' $'humans=unknown\n' $'humans=08\n'; do
    rc=0
    out="$(FAKE_PLAYERS_OUT="$bad_bds_players" MC_REBOOT_ASSUME_REQUIRED=1 MC_AS="${WORK}/as-bds-up" \
        MC_BDS_PLAYERS="${WORK}/players-custom" MC_WHO_CMD="${WORK}/who-empty" run_reboot 2>&1)" || rc=$?
    [[ "$rc" -eq 0 ]] || fail "mc-reboot-if-idle crashed (rc=${rc}) on Bedrock output '${bad_bds_players}': ${out}"
    grep -F -q 'minecraft-bedrock: player count unknown' <<<"$out" \
        || fail "malformed Bedrock player output '${bad_bds_players}' should block reboot: ${out}"
    [[ ! -s "$REBOOT_LOG" ]] || fail "reboot command ran for malformed Bedrock player output '${bad_bds_players}'"
done

# mc-players parses Paper's list line and fails closed otherwise.
fake_rcon="${WORK}/fake-rcon"
cat > "$fake_rcon" <<'EOF'
#!/bin/bash
printf '%s\n' "There are 4 of a max of 20 players online:"
EOF
chmod 755 "$fake_rcon"
players="$(MC_RCON="$fake_rcon" "$ROOT_DIR/ops/reboot/mc-players")"
[[ "$players" == "humans=4" ]] || fail "mc-players parsed ${players}"
cat > "$fake_rcon" <<'EOF'
#!/bin/bash
printf '%s\n' "not a list"
EOF
if MC_RCON="$fake_rcon" "$ROOT_DIR/ops/reboot/mc-players" >/dev/null 2>&1; then
    fail "mc-players accepted an unreadable count"
fi

# mc-bds-players parses a BDS list line from container logs and fails closed.
fake_engine="${WORK}/fake-engine"
cat > "$fake_engine" <<'EOF'
#!/bin/bash
case "${1:-}" in
    inspect) exit 0 ;;
    exec) exit 0 ;;
    logs) printf '%s\n' "There are 3/6 players online:" ;;
    *) exit 1 ;;
esac
EOF
chmod 755 "$fake_engine"
bds_players="$(MC_BDS_ENGINE="$fake_engine" MC_BDS_LIST_WAIT=0 "$ROOT_DIR/ops/reboot/mc-bds-players")"
[[ "$bds_players" == "humans=3" ]] || fail "mc-bds-players parsed ${bds_players}"
cat > "$fake_engine" <<'EOF'
#!/bin/bash
case "${1:-}" in
    inspect) exit 0 ;;
    exec) exit 0 ;;
    logs) printf '%s\n' "no list line" ;;
    *) exit 1 ;;
esac
EOF
chmod 755 "$fake_engine"
if MC_BDS_ENGINE="$fake_engine" MC_BDS_LIST_WAIT=0 "$ROOT_DIR/ops/reboot/mc-bds-players" >/dev/null 2>&1; then
    fail "mc-bds-players accepted an unreadable count"
fi

# mc-rcon reads the env file path and refuses a loose or empty password file.
"$ROOT_DIR/ops/reboot/mc-rcon" --help >/dev/null
if "$ROOT_DIR/ops/reboot/mc-rcon" --env-file "${WORK}/missing.env" list >/dev/null 2>&1; then
    fail "mc-rcon accepted a missing env file"
fi
loose="${WORK}/rcon-loose.env"
printf 'RCON_HOST=127.0.0.1\nRCON_PORT=25575\nRCON_PASSWORD=%s\n' 'test-secret' > "$loose"
chmod 644 "$loose"
if "$ROOT_DIR/ops/reboot/mc-rcon" --env-file "$loose" list >/dev/null 2>&1; then
    fail "mc-rcon accepted a group-readable env file"
fi
empty="${WORK}/rcon-empty.env"
printf 'RCON_HOST=127.0.0.1\nRCON_PORT=25575\nRCON_PASSWORD=\n' > "$empty"
chmod 600 "$empty"
if "$ROOT_DIR/ops/reboot/mc-rcon" --env-file "$empty" list >/dev/null 2>&1; then
    fail "mc-rcon accepted an empty password"
fi
tight="${WORK}/rcon.env"
printf 'RCON_HOST=127.0.0.1\nRCON_PORT=25575\nRCON_PASSWORD=%s\n' 'test-secret' > "$tight"
chmod 600 "$tight"
cat > "${WORK}/mcrcon" <<'EOF'
#!/bin/bash
printf '%s\n' "There are 1 of a max of 20 players online:"
EOF
chmod 755 "${WORK}/mcrcon"
listed="$(PATH="${WORK}:${PATH}" "$ROOT_DIR/ops/reboot/mc-rcon" --env-file "$tight" list)"
[[ "$listed" == "There are 1 of a max of 20 players online:" ]] || fail "mc-rcon output: ${listed}"

# Remaining words are one RCON command. mcrcon would otherwise send "save-all"
# and "flush" as two commands.
cat > "${WORK}/mcrcon" <<'EOF'
#!/bin/bash
printf '%s\n' "$#" > "${MCRCON_ARGS:?}"
printf '%s\n' "$@" >> "${MCRCON_ARGS:?}"
printf '%s\n' ok
EOF
chmod 755 "${WORK}/mcrcon"
args_file="${WORK}/mcrcon.args"
joined="$(MCRCON_ARGS="$args_file" PATH="${WORK}:${PATH}" \
    "$ROOT_DIR/ops/reboot/mc-rcon" --env-file "$tight" save-all flush)"
[[ "$joined" == "ok" ]] || fail "joined mc-rcon did not run: ${joined}"
[[ "$(head -n 1 "$args_file")" == "7" ]] || fail "mc-rcon split the command across mcrcon arguments"
[[ "$(tail -n 1 "$args_file")" == "save-all flush" ]] || fail "mc-rcon did not join the command words"

# Pass 2 dry-run refuses login methods and a port change, and skips ssh on request.
"$ROOT_DIR/ops/harden-extra.sh" --help >/dev/null
if HARDEN_REVERT_AFTER=1s "$ROOT_DIR/ops/harden-extra.sh" --dry-run >/dev/null 2>&1; then
    fail "a 1s ssh revert window should fail"
fi
skipped="$("$ROOT_DIR/ops/harden-extra.sh" --dry-run --skip-ssh)"
grep -q 'sshd step skipped' <<<"$skipped" || fail "skip-ssh did not skip sshd"
grep -q '95-hardening-pass2.conf' <<<"$skipped" || fail "dry-run did not mention the extra sysctl file"

rendered="$("$ROOT_DIR/ops/harden-extra.sh" --dry-run)"
grep -q '^AllowUsers ' <<<"$rendered" && fail "AllowUsers was rendered without --allow-users"
grep -q 'LogLevel VERBOSE' <<<"$rendered" || fail "pass-2 sshd drop-in was not rendered"

bad_dir="${WORK}/bad-ssh"
mkdir -p "$bad_dir"
cp -a "${ROOT_DIR}/ops/hardening/." "$bad_dir/"
printf '\nPasswordAuthentication yes\n' >> "${bad_dir}/sshd-01-hardening-pass2.conf.in"
if HARDEN_SRC_DIR="$bad_dir" "$ROOT_DIR/ops/harden-extra.sh" --dry-run >/dev/null 2>&1; then
    fail "a login-method drop-in was accepted"
fi
cp -a "${ROOT_DIR}/ops/hardening/." "$bad_dir/"
printf '\nPort 2222\n' >> "${bad_dir}/sshd-01-hardening-pass2.conf.in"
if HARDEN_SRC_DIR="$bad_dir" "$ROOT_DIR/ops/harden-extra.sh" --dry-run >/dev/null 2>&1; then
    fail "an SSH port change was accepted"
fi
for bad_line in \
    "permitrootlogin no" \
    "PasswordAuthentication=yes" \
    "port 2222" \
    "Port=2222"
do
    cp -a "${ROOT_DIR}/ops/hardening/." "$bad_dir/"
    printf '\n%s\n' "$bad_line" >> "${bad_dir}/sshd-01-hardening-pass2.conf.in"
    if HARDEN_SRC_DIR="$bad_dir" "$ROOT_DIR/ops/harden-extra.sh" --dry-run >/dev/null 2>&1; then
        fail "sshd guard accepted: ${bad_line}"
    fi
done

grep -q 'OFFSITE_DAILY_KEEP:-7' "${ROOT_DIR}/ops/offsite/bin/mc-offsite"
grep -q 'OFFSITE_WEEKLY_KEEP:-4' "${ROOT_DIR}/ops/offsite/bin/mc-offsite"
grep -q 'DAILY_KEEP=3' "${ROOT_DIR}/ops/offsite/receiver/mc-offsite-recv.conf.example"
grep -q 'WEEKLY_KEEP=2' "${ROOT_DIR}/ops/offsite/receiver/mc-offsite-recv.conf.example"

git -C "$ROOT_DIR" check-ignore -q ops/reboot/rcon.env || fail "rcon.env is not gitignored"
git -C "$ROOT_DIR" check-ignore -q ops/offsite/config/r2.env || fail "r2.env is not gitignored"
git -C "$ROOT_DIR" check-ignore -q ops/offsite/config/offsite.env || fail "offsite.env is not gitignored"
if git -C "$ROOT_DIR" check-ignore -q ops/reboot/rcon.env.example; then
    fail "rcon.env.example should stay tracked"
fi
if git -C "$ROOT_DIR" check-ignore -q ops/offsite/config/r2.env.example; then
    fail "r2.env.example should stay tracked"
fi

# mc-offsite with no target, a bad target, a loose config, and an ssh check.
offsite_home="${WORK}/home"
mkdir -p "$offsite_home"
run_offsite() {
    HOME="$offsite_home" MC_LOCK="${WORK}/offsite.lock" MC_BACKUP_DIR="${WORK}/backups" \
        "$ROOT_DIR/ops/offsite/bin/mc-offsite" "$@"
}
status_out="$(run_offsite --status)"
[[ "$status_out" == "never" ]] || fail "missing status was ${status_out}"
none_out="$(OFFSITE_TARGET=none run_offsite)"
grep -q 'no target configured' <<<"$none_out" || fail "none target did not no-op: ${none_out}"
grep -q '^SKIP ' "${offsite_home}/.local/state/mc-offsite/last" || fail "none target did not record SKIP"
if OFFSITE_TARGET=ftp run_offsite >/dev/null 2>&1; then
    fail "unknown offsite target was accepted"
fi
if OFFSITE_TARGET=ssh OFFSITE_ENCRYPT=gpg run_offsite >/dev/null 2>&1; then
    fail "gpg without a passphrase was accepted"
fi
mkdir -p "${offsite_home}/.config/mc-offsite"
printf 'OFFSITE_TARGET=none\n' > "${offsite_home}/.config/mc-offsite/offsite.env"
chmod 644 "${offsite_home}/.config/mc-offsite/offsite.env"
if run_offsite >/dev/null 2>&1; then
    fail "a group-readable offsite.env was accepted"
fi
rm -f "${offsite_home}/.config/mc-offsite/offsite.env"

key="${WORK}/id_ed25519"
kh="${WORK}/known_hosts"
printf '%s\n' 'not-a-key' > "$key"
printf '%s\n' 'receiver.example ssh-ed25519 AAAA-placeholder' > "$kh"
cat > "${WORK}/ssh" <<'EOF'
#!/bin/bash
last=""
for arg in "$@"; do
    last="$arg"
done
if [[ "$last" == "status" ]]; then
    printf '%s\n' "free_bytes=1"
    exit 0
fi
printf 'unexpected ssh command\n' >&2
exit 1
EOF
chmod 755 "${WORK}/ssh"
check_out="$(PATH="${WORK}:${PATH}" OFFSITE_TARGET=ssh OFFSITE_SSH_HOST=receiver.example \
    OFFSITE_SSH_KEY="$key" OFFSITE_SSH_KNOWN_HOSTS="$kh" run_offsite --check)"
grep -q 'check ok (ssh)' <<<"$check_out" || fail "ssh check failed: ${check_out}"

# Reject leading-zero (octal) and non-numeric retention, age, and R2 cap values
# before any remote call or arithmetic evaluation.
for bad_weekly in 08 010 -1 abc; do
    if PATH="${WORK}:${PATH}" OFFSITE_TARGET=ssh OFFSITE_SSH_HOST=receiver.example \
        OFFSITE_SSH_KEY="$key" OFFSITE_SSH_KNOWN_HOSTS="$kh" \
        OFFSITE_WEEKLY_KEEP="$bad_weekly" run_offsite --check >/dev/null 2>&1; then
        fail "mc-offsite accepted invalid OFFSITE_WEEKLY_KEEP=${bad_weekly}"
    fi
done
for bad_age in 08 010 -1 abc; do
    if PATH="${WORK}:${PATH}" OFFSITE_TARGET=ssh OFFSITE_SSH_HOST=receiver.example \
        OFFSITE_SSH_KEY="$key" OFFSITE_SSH_KNOWN_HOSTS="$kh" \
        OFFSITE_MAX_AGE_H="$bad_age" run_offsite --check >/dev/null 2>&1; then
        fail "mc-offsite accepted invalid OFFSITE_MAX_AGE_H=${bad_age}"
    fi
done

cat > "${WORK}/rclone-check" <<'EOF'
#!/bin/bash
exit 0
EOF
chmod 755 "${WORK}/rclone-check"
mkdir -p "${WORK}/rclone-bin"
ln -sf "${WORK}/rclone-check" "${WORK}/rclone-bin/rclone"
if ! command -v jq >/dev/null 2>&1; then
    ln -sf "${WORK}/rclone-check" "${WORK}/rclone-bin/jq"
fi
for bad_max_gb in 08 010 -1 abc; do
    if PATH="${WORK}/rclone-bin:${PATH}" OFFSITE_TARGET=r2 \
        OFFSITE_RCLONE_REMOTE="fake:bucket" OFFSITE_MAX_GB="$bad_max_gb" \
        run_offsite --check >/dev/null 2>&1; then
        fail "mc-offsite accepted invalid OFFSITE_MAX_GB=${bad_max_gb}"
    fi
done
# Canonical 0 remains valid for weekly retention, max age, and R2 cap.
PATH="${WORK}/rclone-bin:${PATH}" OFFSITE_TARGET=r2 OFFSITE_RCLONE_REMOTE="fake:bucket" \
    OFFSITE_WEEKLY_KEEP=0 OFFSITE_MAX_AGE_H=0 OFFSITE_MAX_GB=0 \
    run_offsite --check >/dev/null || fail "mc-offsite rejected valid 0 config values"

# Receiver rejects a bad archive name before it reads a body.
recv_dir="${WORK}/recv"
mkdir -p "$recv_dir"
printf 'DIR=%s\n' "$recv_dir" > "${WORK}/recv.conf"
if MC_OFFSITE_RECV_CONF="${WORK}/recv.conf" "$ROOT_DIR/ops/offsite/receiver/mc-offsite-recv" put badname 1 abcdef >/dev/null 2>&1; then
    fail "receiver accepted a bad archive name"
fi

# Regression test: overlapping mc-offsite invocations must use isolated stage
# directories so a second run cannot wipe the first run's staged archive after
# MC_LOCK is released (or before the second run acquires MC_LOCK).
race_home="${WORK}/race-home"
race_backups="${WORK}/race-backups"
race_shim="${WORK}/race-bin"
mkdir -p "${race_home}" "${race_backups}" "${race_shim}"
printf 'backup-payload\n' > "${race_backups}/daily-20261206-120000.tar.zst"
cat > "${race_shim}/flock" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
cat > "${race_shim}/numfmt" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "${*: -1}"
EOF
if ! stat -c %Y / >/dev/null 2>&1; then
    cat > "${race_shim}/stat" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "-c" && "${2:-}" == "%Y" ]]; then
    exec /usr/bin/stat -f %m "$3"
fi
if [[ "${1:-}" == "-c" && "${2:-}" == "%s" ]]; then
    exec /usr/bin/stat -f %z "$3"
fi
exec /usr/bin/stat "$@"
EOF
    chmod 755 "${race_shim}/stat"
fi
if ! command -v sha256sum >/dev/null 2>&1; then
    cat > "${race_shim}/sha256sum" <<'EOF'
#!/usr/bin/env bash
exec shasum -a 256 "$@"
EOF
    chmod 755 "${race_shim}/sha256sum"
fi
race_started="${WORK}/race-first-started"
race_release="${WORK}/race-first-release"
race_first_log="${WORK}/race-first.log"
cat > "${race_shim}/ssh" <<EOF
#!/usr/bin/env bash
last="\${*: -1}"
if [[ "\$last" == "put "* ]]; then
    # Run 1 signals that it has released MC_LOCK and started uploading, then
    # waits while Run 2 overlaps it and finishes.
    if [[ ! -e "${race_started}" ]]; then
        : > "${race_started}"
        i=0
        while [[ ! -e "${race_release}" && "\$i" -lt 100 ]]; do
            sleep 0.05
            i=\$((i + 1))
        done
    fi
    body="\$(cat)"
    [[ -n "\$body" ]] || { echo "ERR empty upload body"; exit 1; }
    printf 'OK stored fake\n'
    exit 0
fi
printf 'free_bytes=1\n'
EOF
chmod 755 "${race_shim}/flock" "${race_shim}/numfmt" "${race_shim}/ssh"

# Run 1 starts and pauses inside ssh (after MC_LOCK is released).
HOME="${race_home}" MC_LOCK="${WORK}/race.lock" MC_BACKUP_DIR="${race_backups}" \
    PATH="${race_shim}:${PATH}" OFFSITE_TARGET=ssh OFFSITE_SSH_HOST=receiver.example \
    OFFSITE_SSH_KEY="$key" OFFSITE_SSH_KNOWN_HOSTS="$kh" \
    "$ROOT_DIR/ops/offsite/bin/mc-offsite" >"${race_first_log}" 2>&1 &
race_pid1=$!

waited=0
while [[ ! -e "${race_started}" && "$waited" -lt 100 ]]; do
    sleep 0.05
    waited=$((waited + 1))
done
[[ -e "${race_started}" ]] || fail "first mc-offsite run did not reach ssh upload"

# Run 2 runs with no daily backup (exits early via EXIT trap after wiping STAGE).
HOME="${race_home}" MC_LOCK="${WORK}/race.lock" MC_BACKUP_DIR="${WORK}/race-empty" \
    PATH="${race_shim}:${PATH}" OFFSITE_TARGET=ssh OFFSITE_SSH_HOST=receiver.example \
    OFFSITE_SSH_KEY="$key" OFFSITE_SSH_KNOWN_HOSTS="$kh" \
    "$ROOT_DIR/ops/offsite/bin/mc-offsite" >/dev/null 2>&1 || true

# Run 1 must still finish cleanly, and its stage dir must not have been wiped
# by Run 2 while Run 1 was uploading.
: > "${race_release}"
if ! wait "${race_pid1}"; then
    fail "first mc-offsite run failed when overlapped by a second invocation: $(cat "${race_first_log}")"
fi
# Also verify a concurrent run with a valid backup does not share STAGE:
# trigger a second run whose ssh hook checks whether run 1's stage exists.
race_check_flag="${WORK}/race-stage-count"
cat > "${race_shim}/ssh" <<EOF
#!/usr/bin/env bash
count=0
for d in "${race_home}/.local/state/mc-offsite"/stage*; do
    [[ -d "\$d" ]] && count=\$((count + 1))
done
if [[ ! -e "${race_started}" ]]; then
    : > "${race_started}"
    i=0
    while [[ ! -e "${race_release}" && "\$i" -lt 100 ]]; do
        sleep 0.05
        i=\$((i + 1))
    done
else
    printf '%s\n' "\$count" > "${race_check_flag}"
    : > "${race_release}"
fi
printf 'OK stored fake\n'
EOF
chmod 755 "${race_shim}/ssh"
rm -f "${race_started}" "${race_release}" "${race_check_flag}"
HOME="${race_home}" MC_LOCK="${WORK}/race.lock" MC_BACKUP_DIR="${race_backups}" \
    PATH="${race_shim}:${PATH}" OFFSITE_TARGET=ssh OFFSITE_SSH_HOST=receiver.example \
    OFFSITE_SSH_KEY="$key" OFFSITE_SSH_KNOWN_HOSTS="$kh" \
    "$ROOT_DIR/ops/offsite/bin/mc-offsite" >"${race_first_log}" 2>&1 &
race_pid1=$!
waited=0
while [[ ! -e "${race_started}" && "$waited" -lt 100 ]]; do
    sleep 0.05
    waited=$((waited + 1))
done
[[ -e "${race_started}" ]] || fail "first concurrent mc-offsite run did not reach ssh"
HOME="${race_home}" MC_LOCK="${WORK}/race.lock" MC_BACKUP_DIR="${race_backups}" \
    PATH="${race_shim}:${PATH}" OFFSITE_TARGET=ssh OFFSITE_SSH_HOST=receiver.example \
    OFFSITE_SSH_KEY="$key" OFFSITE_SSH_KNOWN_HOSTS="$kh" \
    "$ROOT_DIR/ops/offsite/bin/mc-offsite" >/dev/null 2>&1 || true
wait "${race_pid1}" || fail "concurrent mc-offsite run 1 failed: $(cat "${race_first_log}")"
[[ "$(cat "${race_check_flag}" 2>/dev/null || echo 0)" -ge 2 ]] \
    || fail "overlapping mc-offsite runs shared a single stage directory (saw $(cat "${race_check_flag}" 2>/dev/null || echo 0))"

if stat -c %Y / >/dev/null 2>&1 \
    && date -d 20200101 +%s >/dev/null 2>&1 \
    && command -v flock >/dev/null 2>&1 \
    && command -v numfmt >/dev/null 2>&1 \
    && command -v sha256sum >/dev/null 2>&1 \
    && command -v jq >/dev/null 2>&1
then
    mkdir -p "${WORK}/lockdir"
    lock_file="${WORK}/lockdir/maintenance.lock"
    flock "$lock_file" -c 'sleep 30' &
    LOCK_HOLDER=$!
    waited=0
    while flock -n "$lock_file" -c true; do
        waited=$((waited + 1))
        if [[ "$waited" -gt 50 ]]; then
            fail "could not observe the held maintenance lock"
        fi
        sleep 0.1
    done
    held="$(MC_REBOOT_ASSUME_REQUIRED=1 MC_LOCK="$lock_file" MC_AS="${WORK}/as-down" \
        MC_WHO_CMD="${WORK}/who-empty" run_reboot --dry-run || true)"
    kill "$LOCK_HOLDER" 2>/dev/null || true
    wait "$LOCK_HOLDER" 2>/dev/null || true
    LOCK_HOLDER=""
    grep -q 'another maintenance job' <<<"$held" || fail "a held lock should skip reboot: ${held}"

    store="${WORK}/r2"
    mkdir -p "${store}/daily" "${store}/weekly" "${WORK}/backups"
    printf '%s\n' 'old-archive' > "${store}/daily/daily-20000101-000000.tar.zst"
    printf '%s\n' 'old' > "${store}/daily/daily-20000101-000000.tar.zst.sha256"
    printf '%s\n' 'world' > "${WORK}/backups/daily-20261206-120000.tar.zst"
    cat > "${WORK}/rclone" <<'EOF'
#!/bin/bash
set -euo pipefail
store="${FAKE_R2_STORE:?}"
remote="${FAKE_R2_REMOTE:?}"
args=()
skip_next=0
for arg in "$@"; do
    if [[ "$skip_next" -eq 1 ]]; then
        skip_next=0
        continue
    fi
    case "$arg" in
        --retries|--low-level-retries|--s3-chunk-size|--s3-upload-concurrency|--bwlimit)
            skip_next=1
            ;;
        --stats-one-line|-v)
            ;;
        *)
            args+=("$arg")
            ;;
    esac
done
cmd="${args[0]:-}"
rel() {
    local p="$1"
    p="${p#"$remote"}"
    p="${p#/}"
    printf '%s\n' "$p"
}
case "$cmd" in
    size)
        if [[ -n "${FAKE_R2_USED_BYTES:-}" ]]; then
            printf '{"bytes":%s,"count":1}\n' "$FAKE_R2_USED_BYTES"
            exit 0
        fi
        bytes=0
        count=0
        while IFS= read -r f; do
            [[ -n "$f" ]] || continue
            size="$(stat -c %s "$f")"
            bytes=$((bytes + size))
            count=$((count + 1))
        done < <(find "$store" -type f)
        printf '{"bytes":%s,"count":%s}\n' "$bytes" "$count"
        ;;
    lsf)
        dir="$(rel "${args[1]}")"
        if [[ -d "${store}/${dir}" ]]; then
            find "${store}/${dir}" -maxdepth 1 -type f -printf '%f\n'
        fi
        ;;
    lsjson)
        path="$(rel "${args[1]}")"
        if [[ ! -f "${store}/${path}" ]]; then
            printf '[]\n'
            exit 0
        fi
        printf '[{"Size":%s}]\n' "$(stat -c %s "${store}/${path}")"
        ;;
    cat)
        path="$(rel "${args[1]}")"
        cat "${store}/${path}"
        ;;
    copyto)
        src="${args[1]}"
        dest="$(rel "${args[2]}")"
        mkdir -p "$(dirname "${store}/${dest}")"
        if [[ -f "$src" ]]; then
            cp "$src" "${store}/${dest}"
        else
            cp "${store}/$(rel "$src")" "${store}/${dest}"
        fi
        ;;
    deletefile)
        rm -f "${store}/$(rel "${args[1]}")"
        ;;
    *)
        printf 'fake rclone: unknown %s\n' "$cmd" >&2
        exit 1
        ;;
esac
EOF
    chmod 755 "${WORK}/rclone"
    r2_out="$(PATH="${WORK}:${PATH}" FAKE_R2_STORE="$store" FAKE_R2_REMOTE="fake:bucket" \
        OFFSITE_TARGET=r2 OFFSITE_RCLONE_REMOTE="fake:bucket" OFFSITE_DAILY_KEEP=1 \
        OFFSITE_WEEKLY_KEEP=1 OFFSITE_MAX_GB=1 OFFSITE_VERIFY_DOWNLOAD=1 \
        run_offsite)"
    grep -q 'download check ok' <<<"$r2_out" || fail "r2 upload did not verify: ${r2_out}"
    [[ -f "${store}/daily/daily-20261206-120000.tar.zst" ]] || fail "daily object missing"
    [[ -f "${store}/weekly/daily-20261206-120000.tar.zst" ]] || fail "weekly object missing"
    [[ ! -e "${store}/daily/daily-20000101-000000.tar.zst" ]] || fail "old daily was not pruned"
    grep -q '^OK r2 ' "${offsite_home}/.local/state/mc-offsite/last" || fail "r2 state was not recorded"
    sidecar="$(cat "${store}/daily/daily-20261206-120000.tar.zst.sha256")"
    grep -q 'daily-20261206-120000.tar.zst' <<<"$sidecar" || fail "sha sidecar missing the name"

    if FAKE_R2_STORE="$store" FAKE_R2_REMOTE="fake:bucket" FAKE_R2_USED_BYTES=2000000000 \
        PATH="${WORK}:${PATH}" OFFSITE_TARGET=r2 OFFSITE_RCLONE_REMOTE="fake:bucket" \
        OFFSITE_MAX_GB=1 run_offsite >/dev/null 2>&1
    then
        fail "r2 upload ignored the size cap"
    fi

    stale="${WORK}/backups/daily-20200101-000000.tar.zst"
    printf '%s\n' 'stale' > "$stale"
    touch -d '2020-01-01 00:00:00' "$stale"
    rm -f "${WORK}/backups/daily-20261206-120000.tar.zst"
    if FAKE_R2_STORE="$store" FAKE_R2_REMOTE="fake:bucket" PATH="${WORK}:${PATH}" \
        OFFSITE_TARGET=r2 OFFSITE_RCLONE_REMOTE="fake:bucket" OFFSITE_MAX_AGE_H=1 \
        run_offsite >/dev/null 2>&1
    then
        fail "a stale backup was uploaded"
    fi
fi

# Regression test: harden-extra.sh step_ssh must refuse while a revert timer
# is already armed, arm the revert timer before modifying SSHD_DEST, and
# restore SSHD_DEST immediately (stopping the timer) if sshd -t or reload fails.
ssh_test_root="${WORK}/harden-ssh-test"
fake_etc_ssh="${ssh_test_root}/etc-ssh"
ssh_shim_bin="${ssh_test_root}/bin"
mkdir -p "${fake_etc_ssh}/sshd_config.d" "${ssh_shim_bin}"
real_cp="$(command -v cp)"
cat > "${ssh_shim_bin}/cp" <<EOF
#!/usr/bin/env bash
if [[ "\${1:-}" == "-a" && "\${2:-}" == "/etc/ssh" ]]; then
    exec "${real_cp}" -a "${fake_etc_ssh}" "\$3"
fi
exec "${real_cp}" "\$@"
EOF
cat > "${ssh_shim_bin}/sshd" <<'EOF'
#!/usr/bin/env bash
if [[ "${FAKE_SSHD_FAIL:-0}" == "1" ]]; then
    exit 1
fi
exit 0
EOF
cat > "${ssh_shim_bin}/systemd-run" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "${SSH_SHIM_LOG:?}"
if [[ "${FAKE_SYSTEMD_RUN_FAIL:-0}" == "1" ]]; then
    exit 1
fi
exit 0
EOF
cat > "${ssh_shim_bin}/systemctl" <<'EOF'
#!/usr/bin/env bash
printf 'systemctl %s\n' "$*" >> "${SSH_SHIM_LOG:?}"
if [[ "${1:-}" == "is-active" ]]; then
    [[ "${FAKE_TIMER_ACTIVE:-0}" == "1" ]]
    exit $?
fi
if [[ "${1:-}" == "reload" && "${FAKE_RELOAD_FAIL:-0}" == "1" ]]; then
    exit 1
fi
if [[ "${1:-}" == "stop" ]]; then
    printf 'stopped\n' >> "${SSH_TIMER_STOPPED:?}"
fi
exit 0
EOF
chmod 755 "${ssh_shim_bin}/cp" "${ssh_shim_bin}/sshd" "${ssh_shim_bin}/systemd-run" "${ssh_shim_bin}/systemctl"

run_step_ssh_case() {
    local case_dir="${ssh_test_root}/$1"
    shift
    mkdir -p "${case_dir}/backup"
    rm -f "${case_dir}/shim.log" "${case_dir}/timer.stopped"
    printf 'previous-dropin\n' > "${fake_etc_ssh}/sshd_config.d/01-hardening-pass2.conf"
    env "$@" \
        PATH="${ssh_shim_bin}:${PATH}" \
        SSH_SHIM_LOG="${case_dir}/shim.log" \
        SSH_TIMER_STOPPED="${case_dir}/timer.stopped" \
        FAKE_DEST="${fake_etc_ssh}/sshd_config.d/01-hardening-pass2.conf" \
        FAKE_BACKUP="${case_dir}/backup" \
        HAR_SCRIPT="${ROOT_DIR}/ops/harden-extra.sh" \
        bash -c '
            set -euo pipefail
            source "$HAR_SCRIPT"
            SSHD_DEST="$FAKE_DEST"
            BACKUP="$FAKE_BACKUP"
            step_ssh
        '
}

# 1. If systemd-run fails, SSHD_DEST must remain unchanged.
if run_step_ssh_case run-fail FAKE_SYSTEMD_RUN_FAIL=1 >/dev/null 2>&1; then
    fail "step_ssh succeeded when systemd-run failed"
fi
[[ "$(cat "${fake_etc_ssh}/sshd_config.d/01-hardening-pass2.conf")" == "previous-dropin" ]] \
    || fail "step_ssh overwrote SSHD_DEST before systemd-run succeeded"

# 2. If a revert timer is already active, step_ssh must refuse without stopping it.
if run_step_ssh_case timer-active FAKE_TIMER_ACTIVE=1 >/dev/null 2>&1; then
    fail "step_ssh applied while revert timer was already active"
fi
[[ "$(cat "${fake_etc_ssh}/sshd_config.d/01-hardening-pass2.conf")" == "previous-dropin" ]] \
    || fail "step_ssh changed SSHD_DEST while revert timer was active"
[[ ! -e "${ssh_test_root}/timer-active/timer.stopped" ]] \
    || fail "step_ssh stopped an already-armed revert timer"

# 3. If systemctl reload ssh fails, SSHD_DEST must be restored and timer stopped.
if run_step_ssh_case reload-fail FAKE_RELOAD_FAIL=1 >/dev/null 2>&1; then
    fail "step_ssh succeeded when systemctl reload ssh failed"
fi
[[ "$(cat "${fake_etc_ssh}/sshd_config.d/01-hardening-pass2.conf")" == "previous-dropin" ]] \
    || fail "step_ssh did not restore SSHD_DEST after reload failure"
[[ -s "${ssh_test_root}/reload-fail/timer.stopped" ]] \
    || fail "step_ssh did not stop the revert timer after reload failure"

# 4. If sshd -t fails, SSHD_DEST must be restored and timer stopped.
if run_step_ssh_case sshd-t-fail FAKE_SSHD_FAIL=1 >/dev/null 2>&1; then
    fail "step_ssh succeeded when sshd -t failed"
fi
[[ "$(cat "${fake_etc_ssh}/sshd_config.d/01-hardening-pass2.conf")" == "previous-dropin" ]] \
    || fail "step_ssh did not restore SSHD_DEST after sshd -t failure"
[[ -s "${ssh_test_root}/sshd-t-fail/timer.stopped" ]] \
    || fail "step_ssh did not stop the revert timer after sshd -t failure"

echo "Host ops checks passed"
