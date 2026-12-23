#!/usr/bin/env bash
# Regression checks for mc-server-update GitHub check-runs + commit-status verdict.
# Stubs podman, curl, and flock so it runs on both macOS and Linux.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCRIPT="${ROOT_DIR}/deploy/bin/mc-server-update"
WORK=""

cleanup() {
    if [[ -n "$WORK" ]]; then
        rm -rf "$WORK"
    fi
}
trap cleanup EXIT

fail() {
    echo "server-update-checks: $*" >&2
    exit 1
}

if ! readlink -f "$SCRIPT" >/dev/null 2>&1 || ! command -v jq >/dev/null 2>&1; then
    echo "Server update check verdict tests skipped (need readlink -f and jq)"
    exit 0
fi

WORK="$(mktemp -d)"
home="${WORK}/home"
quadlet="${home}/.config/containers/systemd/minecraft-dev.container"
image="ghcr.io/kevintcoughlin/minecraft-server"
old_digest="sha256:$(printf '1%.0s' {1..64})"
new_digest="sha256:$(printf '2%.0s' {1..64})"
revision="$(printf 'ab%.0s' {1..20})"
mkdir -p "$(dirname "$quadlet")" "${WORK}/fakebin" "${WORK}/mcbin"
printf '[Container]\nImage=%s:sha-1111111@%s\n' "$image" "$old_digest" > "$quadlet"

cat > "${WORK}/fakebin/flock" <<'FAKE'
#!/bin/bash
exit 0
FAKE
cat > "${WORK}/fakebin/podman" <<'FAKE'
#!/bin/bash
set -euo pipefail
case "${1:-} ${2:-}" in
    "image exists") exit 1 ;;
    "tag "*|"pull "*) exit 0 ;;
    "image inspect")
        case "$*" in
            *'{{.Digest}}'*) echo "${FAKE_DIGEST:?}" ;;
            *image.revision*) echo "${FAKE_REVISION:?}" ;;
            *) exit 1 ;;
        esac
        ;;
    *) exit 1 ;;
esac
FAKE
cat > "${WORK}/fakebin/curl" <<'FAKE'
#!/bin/bash
set -euo pipefail
url="${*: -1}"
case "$url" in
    */check-runs*) printf '%s\n' "${FAKE_CHECKS_JSON:?}" ;;
    */status) printf '%s\n' "${FAKE_STATUS_JSON:?}" ;;
    */commits/*) echo '{"commit":{"message":"a change"}}' ;;
    *) echo "unexpected curl $url" >&2; exit 1 ;;
esac
FAKE
cat > "${WORK}/mcbin/mc-players" <<'FAKE'
#!/bin/bash
echo "humans=0"
FAKE
chmod 755 "${WORK}/fakebin/"* "${WORK}/mcbin/"*

run_verdict() {
    local checks_json=$1 status_json=$2
    env -u MC_LOCK -u XDG_STATE_HOME \
        HOME="$home" MC_WORLD=dev MC_UPDATES=1 MC_BIN="${WORK}/mcbin" \
        PATH="${WORK}/fakebin:${PATH}" \
        FAKE_DIGEST="$new_digest" FAKE_REVISION="$revision" \
        FAKE_CHECKS_JSON="$checks_json" FAKE_STATUS_JSON="$status_json" \
        "$SCRIPT" --dry-run 2>&1
}

green_runs='{"total_count":1,"check_runs":[{"name":"ci","status":"completed","conclusion":"success"}]}'
empty_runs='{"total_count":0,"check_runs":[]}'

# 1. Pending legacy/external commit status with green check-runs must block update.
out="$(run_verdict "$green_runs" '{"state":"pending","statuses":[{"state":"pending","context":"ci/build"}]}')"
grep -q 'still running; not updating' <<<"$out" \
    || fail "pending commit status with green check-runs should block rollout: ${out}"
if grep -q 'would back up' <<<"$out"; then
    fail "pending commit status proceeded to rollout: ${out}"
fi

# 2. Pending commit status with zero check-runs must also report pending, not ok.
out="$(run_verdict "$empty_runs" '{"state":"pending","statuses":[{"state":"pending","context":"ci/build"}]}')"
grep -q 'still running; not updating' <<<"$out" \
    || fail "pending commit status with no check-runs should block rollout: ${out}"

# 3. GitHub returns state=pending with statuses=[] when a repo has no commit
# statuses at all; green check-runs must still pass.
out="$(run_verdict "$green_runs" '{"state":"pending","statuses":[]}')"
grep -q 'all green' <<<"$out" \
    || fail "empty statuses with state=pending should not block green check-runs: ${out}"
grep -q 'would back up' <<<"$out" \
    || fail "green check-runs with empty statuses did not reach dry-run summary: ${out}"

# 4. Failed commit status blocks rollout.
out="$(run_verdict "$green_runs" '{"state":"failure","statuses":[{"state":"failure","context":"ci/build"}]}')"
grep -q 'checks on abababa failed' <<<"$out" \
    || fail "failed commit status did not fail verdict: ${out}"

# 5. Completed check runs with non-green conclusions (such as "stale" or null)
# must fail closed instead of treating the commit as green.
stale_runs='{"total_count":1,"check_runs":[{"name":"ci","status":"completed","conclusion":"stale"}]}'
out="$(run_verdict "$stale_runs" '{"state":"pending","statuses":[]}')"
grep -q 'checks on abababa failed' <<<"$out" \
    || fail "stale check-run conclusion should fail verdict: ${out}"
if grep -q 'would back up' <<<"$out"; then
    fail "stale check-run conclusion proceeded to rollout: ${out}"
fi

null_runs='{"total_count":1,"check_runs":[{"name":"ci","status":"completed","conclusion":null}]}'
out="$(run_verdict "$null_runs" '{"state":"pending","statuses":[]}')"
grep -q 'checks on abababa failed' <<<"$out" \
    || fail "null check-run conclusion should fail verdict: ${out}"
if grep -q 'would back up' <<<"$out"; then
    fail "null check-run conclusion proceeded to rollout: ${out}"
fi

# 6. Allowed completed conclusions (success, skipped, neutral) remain green.
allowed_runs='{"total_count":3,"check_runs":[{"name":"a","status":"completed","conclusion":"success"},{"name":"b","status":"completed","conclusion":"skipped"},{"name":"c","status":"completed","conclusion":"neutral"}]}'
out="$(run_verdict "$allowed_runs" '{"state":"pending","statuses":[]}')"
grep -q 'all green' <<<"$out" \
    || fail "success/skipped/neutral check runs should pass verdict: ${out}"

echo "Server update check verdict tests passed"
