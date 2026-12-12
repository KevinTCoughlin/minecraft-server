#!/usr/bin/env bash
# mc-server-update gives every image it deploys a local repo:sha-<7> tag:
# the running image before the pull moves :main off it, and the pulled image
# after. Fakes stand in for podman and the GitHub API; only --dry-run runs,
# so nothing is backed up or restarted.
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
    echo "server-update-tags: $*" >&2
    exit 1
}

if ! readlink -f "$SCRIPT" >/dev/null 2>&1 \
    || ! command -v jq >/dev/null 2>&1 \
    || ! command -v flock >/dev/null 2>&1
then
    echo "Server update tag checks skipped (need readlink -f, jq, and flock)"
    exit 0
fi

WORK="$(mktemp -d)"
home="${WORK}/home"
quadlet="${home}/.config/containers/systemd/minecraft-dev.container"
image="ghcr.io/kevintcoughlin/minecraft-server"
old_digest="sha256:0123456789ab$(printf '1%.0s' {1..52})"
new_digest="sha256:$(printf '2%.0s' {1..64})"
new_revision="$(printf 'ab%.0s' {1..20})"
mkdir -p "$(dirname "$quadlet")" "${WORK}/fakebin"

cat > "${WORK}/fakebin/podman" <<'FAKE'
#!/bin/bash
set -euo pipefail
printf '%s\n' "$*" >> "${FAKE_PODMAN_LOG:?}"
case "${1:-} ${2:-}" in
    "image exists") [[ "${FAKE_IMAGE_EXISTS:-1}" == 1 ]] ;;
    "tag "*|"pull "*) exit 0 ;;
    "image inspect")
        case "$*" in
            *'{{.Digest}}'*:main) echo "${FAKE_DIGEST:?}" ;;
            *'{{.Digest}}'*) echo "${FAKE_HELD_DIGEST:-${FAKE_DIGEST:?}}" ;;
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
chmod 755 "${WORK}/fakebin/podman" "${WORK}/fakebin/curl"

run_update() {
    local log=$1 exists=$2
    : > "$log"
    env -u MC_LOCK -u XDG_STATE_HOME \
        HOME="$home" MC_WORLD=dev MC_UPDATES=1 MC_BIN="${WORK}/no-bin" \
        PATH="${WORK}/fakebin:${PATH}" \
        FAKE_PODMAN_LOG="$log" FAKE_IMAGE_EXISTS="$exists" FAKE_HELD_DIGEST="${3:-}" \
        FAKE_DIGEST="$new_digest" FAKE_REVISION="$new_revision" \
        "$SCRIPT" --dry-run
}

# Line number of the first exact match, or nothing.
line_of() {
    { grep -n -F -x -- "$1" "$2" || true; } | head -1 | cut -d: -f1
}

# The usual case: the Quadlet pins tag@digest and the image is still local.
printf '[Container]\nImage=%s:sha-1111111@%s\n' "$image" "$old_digest" > "$quadlet"
log="${WORK}/podman.log"
out="$(run_update "$log" 1)" || fail "dry run failed: ${out}"
tag_current="tag ${image}:sha-1111111@${old_digest} ${image}:sha-1111111"
tag_new="tag ${image}:main ${image}:sha-abababa"
pull="pull -q ${image}:main"
cur_line="$(line_of "$tag_current" "$log")"
pull_line="$(line_of "$pull" "$log")"
new_line="$(line_of "$tag_new" "$log")"
[[ -n "$cur_line" ]] || fail "the running image was not tagged: $(cat "$log")"
[[ -n "$pull_line" ]] || fail "the image was not pulled: $(cat "$log")"
[[ -n "$new_line" ]] || fail "the pulled image was not tagged: $(cat "$log")"
(( cur_line < pull_line )) || fail "the running image was tagged after the pull moved :main"
(( pull_line < new_line )) || fail "the new image was tagged before it was pulled"
grep -q "would back up, set Image=${image}:sha-abababa@${new_digest}" <<<"$out" \
    || fail "dry run did not reach its summary: ${out}"
# The sha tag was free, or held by this very image: no second tag is needed.
if grep -E "^tag .*:sha-[0-9a-f]+-[0-9a-f]{12}\$" "$log" >/dev/null; then
    fail "made a digest tag although no other image held the sha tag: $(cat "$log")"
fi

# The pinned image is no longer local: nothing to tag before the pull.
out="$(run_update "$log" 0)" || fail "dry run failed without the old image: ${out}"
if grep -F -x -- "$tag_current" "$log" >/dev/null; then
    fail "tagged a running image that is not in the local store"
fi
[[ -n "$(line_of "$tag_new" "$log")" ]] || fail "the pulled image was not tagged: $(cat "$log")"

# The same commit was rebuilt: same sha tag, another digest. The image that
# holds the tag gets one of its own before the tag moves to the new image.
printf '[Container]\nImage=%s:sha-abababa@%s\n' "$image" "$old_digest" > "$quadlet"
out="$(run_update "$log" 1 "$old_digest")" || fail "dry run failed on a rebuilt commit: ${out}"
tag_held="tag ${image}:sha-abababa ${image}:sha-abababa-0123456789ab"
held_line="$(line_of "$tag_held" "$log")"
new_line="$(line_of "$tag_new" "$log")"
[[ -n "$held_line" ]] || fail "the older build of the commit was left without a tag: $(cat "$log")"
[[ -n "$new_line" ]] || fail "the rebuilt image was not tagged: $(cat "$log")"
(( held_line < new_line )) || fail "the sha tag moved before the older build got its own"

# An Image= line that is not this repository's sha-<7>@digest pin is left alone.
printf '[Container]\nImage=ghcr.io/example/other:latest\n' > "$quadlet"
out="$(run_update "$log" 1)" || fail "dry run failed on a foreign pin: ${out}"
if grep -E '^(image exists|tag) ghcr\.io/example' "$log" >/dev/null; then
    fail "tried to tag an image that is not a sha pin: $(cat "$log")"
fi

echo "Server update tag checks passed"
