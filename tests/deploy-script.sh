#!/usr/bin/env bash
# Regression checks for scripts/deploy.sh:
# - Must read the final line of .env even when .env has no trailing newline.
# - Must not fail with "USER: unbound variable" under set -u when USER is unset.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORK_DIR="$(mktemp -d)"
cleanup() {
    rm -rf "$WORK_DIR"
}
trap cleanup EXIT

fail() {
    echo "deploy-script: $*" >&2
    exit 1
}

# Stage an isolated copy of the project layout so .env and stubbed ssh/rsync
# never touch the repository tree.
mkdir -p \
    "$WORK_DIR/project/scripts" \
    "$WORK_DIR/project/docker" \
    "$WORK_DIR/project/server/config" \
    "$WORK_DIR/project/server/plugins" \
    "$WORK_DIR/fakebin"

cp "$ROOT_DIR/scripts/deploy.sh" "$WORK_DIR/project/scripts/deploy.sh"
chmod +x "$WORK_DIR/project/scripts/deploy.sh"

for f in \
    server/.paper-version \
    server/server.properties \
    server/bukkit.yml \
    server/commands.yml \
    server/help.yml \
    server/permissions.yml \
    server/spigot.yml \
    server/config/paper-global.yml \
    server/config/paper-world-defaults.yml; do
    : > "$WORK_DIR/project/$f"
done

SSH_LOG="$WORK_DIR/ssh.log"
RSYNC_LOG="$WORK_DIR/rsync.log"

cat > "$WORK_DIR/fakebin/ssh" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "${SSH_LOG:?}"
exit 0
EOF
cat > "$WORK_DIR/fakebin/rsync" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "${RSYNC_LOG:?}"
exit 0
EOF
chmod +x "$WORK_DIR/fakebin/ssh" "$WORK_DIR/fakebin/rsync"

# Test 1: .env without a trailing newline must still load the last key (DEPLOY_HOST).
: > "$SSH_LOG"
: > "$RSYNC_LOG"
printf 'DEPLOY_USER=mc\nDEPLOY_PORT=2222\nDEPLOY_HOST=192.0.2.10' > "$WORK_DIR/project/.env"
rc=0
out="$(
    env -u DEPLOY_HOST -u DEPLOY_USER -u DEPLOY_PATH -u DEPLOY_PORT \
        PATH="$WORK_DIR/fakebin:$PATH" \
        SSH_LOG="$SSH_LOG" \
        RSYNC_LOG="$RSYNC_LOG" \
        bash "$WORK_DIR/project/scripts/deploy.sh" 2>&1
)" || rc=$?
[[ "$rc" -eq 0 ]] || fail "deploy.sh failed when .env lacks trailing newline (rc=${rc}): ${out}"
grep -Fq 'Deploying to mc@192.0.2.10:minecraft-server' <<<"$out" \
    || fail "did not load DEPLOY_HOST from final .env line without newline: ${out}"
grep -Fq -- '-p 2222 mc@192.0.2.10 ' "$SSH_LOG" \
    || fail "ssh did not receive expected port/target: $(cat "$SSH_LOG")"

# Test 2: Unset USER with DEPLOY_USER defined in .env must not abort with unbound variable.
: > "$SSH_LOG"
: > "$RSYNC_LOG"
printf 'DEPLOY_HOST=192.0.2.11\nDEPLOY_USER=deploybot\n' > "$WORK_DIR/project/.env"
rc=0
out="$(
    env -u USER -u DEPLOY_HOST -u DEPLOY_USER -u DEPLOY_PATH -u DEPLOY_PORT \
        PATH="$WORK_DIR/fakebin:$PATH" \
        SSH_LOG="$SSH_LOG" \
        RSYNC_LOG="$RSYNC_LOG" \
        bash "$WORK_DIR/project/scripts/deploy.sh" 2>&1
)" || rc=$?
[[ "$rc" -eq 0 ]] || fail "deploy.sh failed with unset USER and .env DEPLOY_USER (rc=${rc}): ${out}"
grep -Fq 'Deploying to deploybot@192.0.2.11:minecraft-server' <<<"$out" \
    || fail "unexpected target when USER is unset: ${out}"

# Test 3: Unset USER and no DEPLOY_USER anywhere falls back cleanly to id -un.
: > "$SSH_LOG"
: > "$RSYNC_LOG"
rm -f "$WORK_DIR/project/.env"
expected_user="$(id -un)"
rc=0
out="$(
    env -u USER -u DEPLOY_USER -u DEPLOY_PATH -u DEPLOY_PORT \
        DEPLOY_HOST=192.0.2.12 \
        PATH="$WORK_DIR/fakebin:$PATH" \
        SSH_LOG="$SSH_LOG" \
        RSYNC_LOG="$RSYNC_LOG" \
        bash "$WORK_DIR/project/scripts/deploy.sh" 2>&1
)" || rc=$?
[[ "$rc" -eq 0 ]] || fail "deploy.sh failed with unset USER and fallback default (rc=${rc}): ${out}"
grep -Fq "Deploying to ${expected_user}@192.0.2.12:minecraft-server" <<<"$out" \
    || fail "did not fall back to id -un (${expected_user}): ${out}"

if command -v shellcheck >/dev/null 2>&1; then
    shellcheck -s bash "$ROOT_DIR/scripts/deploy.sh" "${BASH_SOURCE[0]}"
fi

echo "deploy.sh checks passed"
