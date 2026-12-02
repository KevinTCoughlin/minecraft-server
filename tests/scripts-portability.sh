#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORK_DIR="${ROOT_DIR}/.script-portability-test"
SERVER_DIR="${WORK_DIR}/server"
BACKUP_DIR="${WORK_DIR}/backups"

cleanup() {
    rm -rf "$WORK_DIR"
}
trap cleanup EXIT

rm -rf "$WORK_DIR"
mkdir -p "$SERVER_DIR/world" "$SERVER_DIR/parkour" "$BACKUP_DIR"
: > "$SERVER_DIR/world/level.dat"
: > "$SERVER_DIR/parkour/level.dat"
: > "$SERVER_DIR/world/data.txt"

for index in 1 2 3; do
    archive="${BACKUP_DIR}/minecraft-backup-20000101-00000${index}.tar.gz"
    tar -czf "$archive" -C "$SERVER_DIR" world
    sleep 1
done

SERVER_DIR="$SERVER_DIR" BACKUP_DIR="$BACKUP_DIR" MAX_BACKUPS=2 \
    "$ROOT_DIR/scripts/backup.sh"

backup_count=$(find "$BACKUP_DIR" -type f -name 'minecraft-backup-*.tar.gz' | wc -l | tr -d ' ')
[[ "$backup_count" == "2" ]]
# Test archives use controlled, whitespace-free names.
# shellcheck disable=SC2012
latest_backup=$(ls -1t "$BACKUP_DIR"/minecraft-backup-*.tar.gz | head -1)
tar -tzf "$latest_backup" | grep -q '^parkour/level.dat$'
tar -tzf "$latest_backup" | grep -q '^world/level.dat$'

SERVER_DIR="$SERVER_DIR" "$ROOT_DIR/scripts/update-paper.sh" --help >/dev/null

if grep -Eq 'mapfile|find .*(-printf|-maxdepth|-mindepth)|sort -V' \
    "$ROOT_DIR/scripts/backup.sh" \
    "$ROOT_DIR/scripts/update-paper.sh" \
    "$ROOT_DIR/scripts/jvm-opts.sh" \
    "$ROOT_DIR/scripts/measure-compact-headers.sh"; then
    echo "GNU-only shell construct found" >&2
    exit 1
fi

grep -q 'command -v shasum' "$ROOT_DIR/scripts/update-paper.sh"

# 26.3 builds 271 and 272 regressed default disconnect leave messages.
# The selector must skip them and still accept 273 or newer. Other
# Minecraft versions do not use this deny list.
if ! command -v jq >/dev/null 2>&1; then
    echo "jq is required to test Paper build selection" >&2
    exit 1
fi
(
    UPDATE_PAPER_SOURCE_ONLY=1
    # shellcheck disable=SC1091
    source "$ROOT_DIR/scripts/update-paper.sh"
    denied=$(printf '%s\n' "${DENIED_PAPER_26_3_BUILDS[@]}" | jq -sc '.')
    [[ "$denied" == "$(jq -nc '[271,272]')" ]]

    stable_builds='[
        {"id":270,"channel":"STABLE","downloads":{"server:default":{"url":"a"}}},
        {"id":271,"channel":"STABLE","downloads":{"server:default":{"url":"b"}}},
        {"id":272,"channel":"STABLE","downloads":{"server:default":{"url":"c"}}},
        {"id":273,"channel":"STABLE","downloads":{"server:default":{"url":"d"}}},
        {"id":274,"channel":"STABLE","downloads":{"server:default":{"url":"e"}}}
    ]'
    got=$(select_paper_build "$denied" <<< "$stable_builds" | jq -r '.id')
    [[ "$got" == "274" ]]

    capped='[
        {"id":270,"channel":"STABLE","downloads":{"server:default":{"url":"a"}}},
        {"id":271,"channel":"STABLE","downloads":{"server:default":{"url":"b"}}},
        {"id":272,"channel":"STABLE","downloads":{"server:default":{"url":"c"}}}
    ]'
    got=$(select_paper_build "$denied" <<< "$capped" | jq -r '.id')
    [[ "$got" == "270" ]]

    # No stable build: still refuse 271 and take the newer allowed build.
    unstable='[
        {"id":271,"channel":"ALPHA","downloads":{"server:default":{"url":"b"}}},
        {"id":273,"channel":"ALPHA","downloads":{"server:default":{"url":"d"}}}
    ]'
    got=$(select_paper_build "$denied" <<< "$unstable" | jq -r '.id')
    [[ "$got" == "273" ]]

    # An empty deny list is what non-26.3 versions pass in.
    got=$(select_paper_build '[]' <<< "$capped" | jq -r '.id')
    [[ "$got" == "272" ]]
)

"$ROOT_DIR/tests/jvm-opts.sh"
"$ROOT_DIR/tests/compact-headers.sh"
echo "Script portability checks passed"
