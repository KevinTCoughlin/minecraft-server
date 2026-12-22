#!/usr/bin/env bash
# Regression checks for fail-closed player-count parsing in mc-lib.sh (mc_idle)
# and mc-chunky-idle. Malformed, empty, non-numeric, or leading-zero output from
# mc-players must be treated as busy (never idle and never crashing under set -u
# or bash octal arithmetic).
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
LIB="${ROOT_DIR}/deploy/bin/mc-lib.sh"
CHUNKY="${ROOT_DIR}/deploy/bin/mc-chunky-idle"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

fail() {
    echo "idle-player-count: $*" >&2
    exit 1
}

if ! readlink -f "$CHUNKY" >/dev/null 2>&1; then
    echo "Idle player-count checks skipped (need readlink -f)"
    exit 0
fi

home="${WORK}/home"
fakebin="${WORK}/fakebin"
mcbin="${WORK}/mcbin"
rcon_log="${WORK}/rcon.log"
mkdir -p "$home" "$fakebin" "$mcbin" "${WORK}/data"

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
printf '%s' "${FAKE_PLAYERS_OUT:-}"
FAKE
cat > "${mcbin}/mc-rcon" <<'FAKE'
#!/bin/bash
printf '%s\n' "$*" >> "${FAKE_RCON_LOG:?}"
FAKE
chmod 755 "${fakebin}/"* "${mcbin}/"*

run_mc_idle() {
    local players_out=$1
    local rc=0
    HOME="$home" MC_WORLD=dev MC_BIN="$mcbin" PATH="${fakebin}:${PATH}" \
        FAKE_PLAYERS_OUT="$players_out" \
        bash -euo pipefail -c '
            source "$1"
            if mc_idle; then
                echo "IDLE"
            else
                echo "BUSY"
            fi
        ' _ "$LIB" 2>&1 || rc=$?
    return "$rc"
}

run_chunky() {
    local players_out=$1
    : > "$rcon_log"
    HOME="$home" XDG_STATE_HOME="${WORK}/state" \
        MC_WORLD=dev MC_CHUNKY=1 MC_BIN="$mcbin" MC_DATA="${WORK}/data" \
        MC_LOCK="${WORK}/no-lock" PATH="${fakebin}:${PATH}" \
        FAKE_PLAYERS_OUT="$players_out" FAKE_RCON_LOG="$rcon_log" \
        "$CHUNKY" 2>&1
}

# 1. Valid counts in mc_idle
out="$(run_mc_idle $'humans=0\n')" || fail "mc_idle crashed on humans=0: ${out}"
grep -Fxq "IDLE" <<<"$out" || fail "mc_idle did not report IDLE for humans=0: ${out}"

out="$(run_mc_idle $'humans=3\n')" || fail "mc_idle crashed on humans=3: ${out}"
grep -Fxq "BUSY" <<<"$out" || fail "mc_idle did not report BUSY for humans=3: ${out}"

# 2. Malformed/empty/octal outputs must fail closed as BUSY without crashing.
for bad in "" $'0\n' $'humans=unknown\n' $'humans=08\n' $'humans=-1\n'; do
    rc=0
    out="$(run_mc_idle "$bad")" || rc=$?
    (( rc == 0 )) || fail "mc_idle crashed (rc=${rc}) on '${bad}': ${out}"
    grep -Fxq "BUSY" <<<"$out" || fail "mc_idle failed open on '${bad}': ${out}"
    grep -Fq "player count unknown" <<<"$out" || fail "mc_idle missing unknown log on '${bad}': ${out}"
done

# 3. Valid counts in mc-chunky-idle
out="$(run_chunky $'humans=0\n')" || fail "mc-chunky-idle crashed on humans=0: ${out}"
grep -Fxq "chunky continue" "$rcon_log" || fail "mc-chunky-idle did not resume on humans=0: $(cat "$rcon_log")"

out="$(run_chunky $'humans=2\n')" || fail "mc-chunky-idle crashed on humans=2: ${out}"
grep -Fxq "chunky pause" "$rcon_log" || fail "mc-chunky-idle did not pause on humans=2: $(cat "$rcon_log")"

# 4. Malformed/empty/octal outputs in mc-chunky-idle must pause Chunky and exit 0.
for bad in "" $'0\n' $'humans=unknown\n' $'humans=08\n' $'humans=-1\n'; do
    rc=0
    out="$(run_chunky "$bad")" || rc=$?
    (( rc == 0 )) || fail "mc-chunky-idle crashed (rc=${rc}) on '${bad}': ${out}"
    grep -Fxq "chunky pause" "$rcon_log" || fail "mc-chunky-idle did not pause on '${bad}': log=$(cat "$rcon_log") out=${out}"
    if grep -Fxq "chunky continue" "$rcon_log"; then
        fail "mc-chunky-idle resumed Chunky on '${bad}'"
    fi
done

echo "Idle player-count checks passed"
