#!/usr/bin/env bash
# Regression checks for deploy/bin/mc-chunky-idle:
# - Must abort before `chunky start` when an earlier RCON setup command fails
#   (brace group with `|| true` previously disabled `set -e` inside the group).
# - Must not mark nether-started on Chunky failure/error output containing the
#   word "task" or "running" (e.g., "Failed to start task", "No tasks running").
# - Must match world names literally in tasks.log (not as regexes where `.`
#   matches arbitrary characters).
# - Must write marker timestamps portably without GNU-only `date -Is`.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CHUNKY="${ROOT_DIR}/deploy/bin/mc-chunky-idle"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

fail() {
    echo "chunky-idle: $*" >&2
    exit 1
}

if ! readlink -f "$CHUNKY" >/dev/null 2>&1; then
    echo "Chunky idle checks skipped (need readlink -f)"
    exit 0
fi

home="${WORK}/home"
fakebin="${WORK}/fakebin"
mcbin="${WORK}/mcbin"
rcon_log="${WORK}/rcon.log"
mkdir -p "$home" "$fakebin" "$mcbin"

cat > "${fakebin}/systemctl" <<'FAKE'
#!/bin/bash
exit 0
FAKE
cat > "${fakebin}/logger" <<'FAKE'
#!/bin/bash
exit 0
FAKE
cat > "${mcbin}/mc-players" <<'FAKE'
#!/bin/bash
printf 'humans=0\n'
FAKE
cat > "${mcbin}/mc-rcon" <<'FAKE'
#!/bin/bash
printf '%s\n' "$*" >> "${FAKE_RCON_LOG:?}"
case "${FAKE_RCON_MODE:-ok}" in
    fail_world)
        if [[ "$*" == "chunky world "* ]]; then
            printf 'RCON connection refused\n'
            exit 1
        fi
        printf 'Task started for minecraft:overworld\n'
        exit 0
        ;;
    fail_start_msg)
        if [[ "$*" == "chunky start" ]]; then
            printf 'Failed to start task: no tasks running\n'
            exit 0
        fi
        printf 'ok\n'
        exit 0
        ;;
    ok)
        if [[ "$*" == "chunky start" ]]; then
            printf 'Task started for minecraft:the_nether in circle at 0, 0 with radius 1000.\n'
        else
            printf 'ok\n'
        fi
        exit 0
        ;;
esac
FAKE
chmod 755 "${fakebin}/"* "${mcbin}/"*

new_env() {
    local name=$1
    CASE_DIR="${WORK}/${name}"
    CASE_STATE="${CASE_DIR}/state"
    CASE_DATA="${CASE_DIR}/data"
    mkdir -p "${CASE_STATE}" "${CASE_DATA}/plugins/Chunky" "${CASE_DATA}/logs"
    : > "$rcon_log"
}

run_chunky() {
    local mode=$1
    shift || true
    HOME="$home" XDG_STATE_HOME="${CASE_STATE}" \
        MC_WORLD=dev MC_CHUNKY=1 MC_BIN="$mcbin" MC_DATA="${CASE_DATA}" \
        MC_LOCK="${WORK}/no-lock" PATH="${fakebin}:${PATH}" \
        FAKE_RCON_MODE="$mode" FAKE_RCON_LOG="$rcon_log" \
        "$@" \
        "$CHUNKY" 2>&1
}

# 1. If `chunky world` fails, mc-chunky-idle must NOT proceed to `chunky start`
#    (which would start pregen on the wrong world) and must NOT write nether-started.
new_env "fail-world"
printf '2026-12-01 completed world=minecraft:overworld radius=1000\n' > "${CASE_DATA}/plugins/Chunky/tasks.log"
out="$(run_chunky fail_world)" || fail "fail_world exited non-zero: ${out}"
if grep -Fxq "chunky start" "$rcon_log"; then
    fail "mc-chunky-idle invoked 'chunky start' even after 'chunky world' failed: $(cat "$rcon_log")"
fi
if [[ -e "${CASE_STATE}/mc-chunky-idle/nether-started" ]]; then
    fail "mc-chunky-idle marked nether-started after 'chunky world' failed"
fi

# 2. If `chunky start` replies with an error containing "task"/"running",
#    mc-chunky-idle must NOT mark nether-started.
new_env "fail-start-msg"
printf '2026-12-01 completed world=minecraft:overworld radius=1000\n' > "${CASE_DATA}/plugins/Chunky/tasks.log"
out="$(run_chunky fail_start_msg)" || fail "fail_start_msg exited non-zero: ${out}"
if [[ -e "${CASE_STATE}/mc-chunky-idle/nether-started" ]]; then
    fail "mc-chunky-idle falsely marked nether-started on error output: ${out}"
fi

# 3. World names containing regex metacharacters (.) must match literally in tasks.log.
new_env "literal-world"
printf '2026-12-01 completed world=minecraft:worldXover radius=1000\n' > "${CASE_DATA}/plugins/Chunky/tasks.log"
out="$(run_chunky ok env MC_CHUNKY_OVERWORLD="minecraft:world.over" MC_CHUNKY_NETHER="minecraft:world.nether")" \
    || fail "literal-world exited non-zero: ${out}"
if [[ -e "${CASE_STATE}/mc-chunky-idle/overworld-done" ]]; then
    fail "mc-chunky-idle treated '.' as regex wildcard and matched worldXover for world.over"
fi
if grep -Fxq "chunky start" "$rcon_log"; then
    fail "mc-chunky-idle started nether after regex false-positive match on overworld"
fi

# 4. Happy path: overworld completed -> starts nether once, writes markers portably,
#    and subsequent nether completion writes pregen-done without running RCON.
new_env "happy-path"
printf '2026-12-01 completed world=minecraft:overworld radius=1000\n' > "${CASE_DATA}/plugins/Chunky/tasks.log"
out="$(run_chunky ok)" || fail "happy-path exited non-zero: ${out}"
[[ -f "${CASE_STATE}/mc-chunky-idle/overworld-done" ]] || fail "overworld-done marker not written"
[[ -f "${CASE_STATE}/mc-chunky-idle/nether-started" ]] || fail "nether-started marker not written"
grep -Fxq "chunky world minecraft:the_nether" "$rcon_log" || fail "missing chunky world command"
grep -Fxq "chunky start" "$rcon_log" || fail "missing chunky start command"

printf '2026-12-01 completed world=minecraft:the_nether radius=1000\n' >> "${CASE_DATA}/plugins/Chunky/tasks.log"
: > "$rcon_log"
out="$(run_chunky ok)" || fail "pregen-done exited non-zero: ${out}"
[[ -f "${CASE_STATE}/mc-chunky-idle/nether-done" ]] || fail "nether-done marker not written"
[[ -f "${CASE_STATE}/mc-chunky-idle/pregen-done" ]] || fail "pregen-done marker not written"
if [[ -s "$rcon_log" ]]; then
    fail "mc-chunky-idle ran RCON after pregen-done: $(cat "$rcon_log")"
fi

if command -v shellcheck >/dev/null 2>&1; then
    shellcheck -s bash "$CHUNKY" "${BASH_SOURCE[0]}"
fi

echo "Chunky idle checks passed"
