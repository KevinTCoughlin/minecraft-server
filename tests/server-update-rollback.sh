#!/usr/bin/env bash
# mc-server-update's rollout and rollback, with stand-ins for podman, the
# GitHub API, systemctl, mc-players and mc-backup. An image that fails its
# health check is rolled back and not tried again the same day.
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
    echo "server-update-rollback: $*" >&2
    exit 1
}

if ! readlink -f "$SCRIPT" >/dev/null 2>&1 \
    || ! command -v jq >/dev/null 2>&1 \
    || ! command -v flock >/dev/null 2>&1
then
    echo "Server update rollback checks skipped (need readlink -f, jq, and flock)"
    exit 0
fi

WORK="$(mktemp -d)"
home="${WORK}/home"
quadlet="${home}/.config/containers/systemd/minecraft-dev.container"
state="${home}/.local/state/mc-server-update"
data="${WORK}/data"
calls="${WORK}/calls.log"
image="ghcr.io/kevintcoughlin/minecraft-server"
old_digest="sha256:$(printf '1%.0s' {1..64})"
bad_digest="sha256:$(printf '2%.0s' {1..64})"
good_digest="sha256:$(printf '3%.0s' {1..64})"
revision="$(printf 'ab%.0s' {1..20})"
old_line="Image=${image}:sha-1111111@${old_digest}"
mkdir -p "$(dirname "$quadlet")" "${WORK}/fakebin" "${WORK}/mcbin" "${data}/logs"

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
            *) echo "unexpected podman image inspect: $*" >&2; exit 1 ;;
        esac
        ;;
    *) echo "unexpected podman $*" >&2; exit 1 ;;
esac
FAKE
cat > "${WORK}/fakebin/curl" <<'FAKE'
#!/bin/bash
set -euo pipefail
url="${*: -1}"
case "$url" in
    */check-runs*) echo '{"total_count":1,"check_runs":[{"name":"ci","status":"completed","conclusion":"success"}]}' ;;
    */status) echo '{"state":"success","statuses":[]}' ;;
    */commits/*) echo '{"commit":{"message":"a change"}}' ;;
    *) echo "unexpected curl $url" >&2; exit 1 ;;
esac
FAKE
# restart: fails while the Quadlet names the image in FAKE_BAD_DIGEST, and
# otherwise writes the log line the health check looks for.
cat > "${WORK}/fakebin/systemctl" <<'FAKE'
#!/bin/bash
set -euo pipefail
printf 'systemctl %s\n' "$*" >> "${FAKE_CALLS:?}"
case "$*" in
    "--user restart "*)
        if [[ -n "${FAKE_BAD_DIGEST:-}" ]] && grep -q -F "@${FAKE_BAD_DIGEST}" "${FAKE_QUADLET:?}"; then
            exit 1
        fi
        echo '[00:00:00] [Server thread/INFO]: Done (1.0s)! For help, type "help"' > "${FAKE_DATA:?}/logs/latest.log"
        ;;
esac
FAKE
cat > "${WORK}/mcbin/mc-players" <<'FAKE'
#!/bin/bash
echo "humans=0"
FAKE
cat > "${WORK}/mcbin/mc-backup" <<'FAKE'
#!/bin/bash
printf 'mc-backup %s\n' "$*" >> "${FAKE_CALLS:?}"
FAKE
chmod 755 "${WORK}/fakebin/"* "${WORK}/mcbin/"*

# run_update DIGEST [args...]: prints the script's output, returns its status.
run_update() {
    local digest=$1
    shift
    : > "$calls"
    env -u MC_LOCK -u XDG_STATE_HOME \
        HOME="$home" MC_WORLD=dev MC_UPDATES=1 MC_BIN="${WORK}/mcbin" MC_DATA="$data" \
        MC_UPDATE_START=0000 MC_UPDATE_DEADLINE=2359 MC_HEALTH_TRIES=1 MC_HEALTH_SLEEP=0 \
        PATH="${WORK}/fakebin:${PATH}" \
        FAKE_CALLS="$calls" FAKE_QUADLET="$quadlet" FAKE_DATA="$data" \
        FAKE_BAD_DIGEST="$bad_digest" FAKE_DIGEST="$digest" FAKE_REVISION="$revision" \
        "$SCRIPT" "$@" 2>&1
}
count() { grep -c -- "$1" "$calls" || true; }

printf '[Container]\n%s\n' "$old_line" > "$quadlet"

# 1. The new image does not come up: rolled back, and remembered.
rc=0
out="$(run_update "$bad_digest")" || rc=$?
[[ "$rc" -eq 1 ]] || fail "a failed rollout should exit 1, got ${rc}: ${out}"
grep -q "rolled back to" <<<"$out" || fail "the rollback was not reported: ${out}"
grep -q -F -x "$old_line" "$quadlet" || fail "the Quadlet was not restored: $(cat "$quadlet")"
[[ "$(count '^mc-backup ')" == 1 ]] || fail "expected one pre-update backup: $(cat "$calls")"
[[ "$(count 'restart')" == 2 ]] || fail "expected a rollout and a rollback restart: $(cat "$calls")"
grep -q "^${bad_digest} " "${state}/failed" || fail "the failed image was not recorded: $(cat "${state}/failed" 2>&1)"

# 2. The timer fires again: the same image is left alone.
rc=0
out="$(run_update "$bad_digest")" || rc=$?
[[ "$rc" -eq 0 ]] || fail "the second run should exit 0, got ${rc}: ${out}"
grep -q "not trying it again today" <<<"$out" || fail "the second run did not say why it stopped: ${out}"
[[ ! -s "$calls" ]] || fail "the second run backed up or restarted: $(cat "$calls")"
grep -q -F -x "$old_line" "$quadlet" || fail "the second run changed the Quadlet"

# 3. --now tries again.
rc=0
out="$(run_update "$bad_digest" --now)" || rc=$?
[[ "$rc" -eq 1 ]] || fail "--now should have tried again and failed, got ${rc}: ${out}"
[[ "$(count 'restart')" == 2 ]] || fail "--now did not try the image again: $(cat "$calls")"

# 4. So does the next day.
printf '%s 2000-01-01 abababa\n' "$bad_digest" > "${state}/failed"
rc=0
out="$(run_update "$bad_digest")" || rc=$?
[[ "$rc" -eq 1 ]] || fail "the next day should try once more, got ${rc}: ${out}"
[[ "$(count 'restart')" == 2 ]] || fail "the next day did not try the image again: $(cat "$calls")"
grep -q "^${bad_digest} $(TZ=America/Los_Angeles date +%F) " "${state}/failed" \
    || fail "the new failure did not update the record: $(cat "${state}/failed")"

# 5. A new image is tried at once, and its success clears the record.
rc=0
out="$(run_update "$good_digest")" || rc=$?
[[ "$rc" -eq 0 ]] || fail "a good image should roll out, got ${rc}: ${out}"
grep -q -F -x "Image=${image}:sha-abababa@${good_digest}" "$quadlet" || fail "the Quadlet was not updated: $(cat "$quadlet")"
[[ ! -e "${state}/failed" ]] || fail "the failure record outlived a good rollout"
grep -q " abababa ${good_digest}\$" "${state}/history" || fail "the rollout is not in the history"
grep -q -F -x "$old_line" "${state}/minecraft-dev.container.prev" || fail "the .prev Quadlet is not the image before the rollout"

echo "Server update rollback checks passed"
