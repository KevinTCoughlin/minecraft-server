#!/usr/bin/env bash
# Guards for mc-image-prune: dry run, the maintenance lock, and which images
# are kept. A fake podman stands in for the daemon. Nothing here deletes a
# real image.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCRIPT="${ROOT_DIR}/deploy/bin/mc-image-prune"
TIMER="${ROOT_DIR}/deploy/systemd/mc-image-prune.timer"
SERVICE="${ROOT_DIR}/deploy/systemd/mc-image-prune.service"
README="${ROOT_DIR}/deploy/README.md"
WORK=""
LOCK_HOLDER=""

# flock(1) forks the command and the child inherits the lock fd, so the
# child has to die before flock itself or the lock stays held.
release_lock() {
    local pid=$1 child
    [[ -n "$pid" ]] || return 0
    for child in $(ps --ppid "$pid" -o pid= 2>/dev/null || true); do
        kill "$child" 2>/dev/null || true
    done
    kill "$pid" 2>/dev/null || true
    wait "$pid" 2>/dev/null || true
}

cleanup() {
    release_lock "$LOCK_HOLDER"
    LOCK_HOLDER=""
    if [[ -n "$WORK" ]]; then
        rm -rf "$WORK"
    fi
}
trap cleanup EXIT

fail() {
    echo "image-prune: $*" >&2
    exit 1
}

grep -q 'SPDX-License-Identifier: MIT' "$SCRIPT" || fail "script missing SPDX header"
grep -q 'SPDX-License-Identifier: MIT' "$SERVICE" || fail "service missing SPDX header"
grep -q 'SPDX-License-Identifier: MIT' "$TIMER" || fail "timer missing SPDX header"
grep -q 'mc_lock' "$SCRIPT" || fail "script does not take the maintenance lock"
# A blanket prune deletes the rollback image, which is normally untagged.
if grep -Eq '^[^#]*podman (image|system) prune' "$SCRIPT"; then
    fail "script must not blanket-prune images"
fi
grep -q 'Type=oneshot' "$SERVICE" || fail "service is not oneshot"
grep -q 'IOSchedulingClass=idle' "$SERVICE" || fail "service is not idle IO"
grep -q 'SyslogIdentifier=mc-image-prune' "$SERVICE" || fail "service syslog id"
grep -q 'ExecStart=%h/.local/bin/mc-image-prune' "$SERVICE" || fail "service ExecStart"
grep -q 'Persistent=true' "$TIMER" || fail "timer is not persistent"
grep -q 'RandomizedDelaySec=' "$TIMER" || fail "timer has no jitter"
calendar=$(grep '^OnCalendar=' "$TIMER" || true)
grep -q 'Sun' <<<"$calendar" || fail "timer is not weekly on Sunday: ${calendar}"
grep -q '08:30:00' <<<"$calendar" || fail "timer is not 08:30: ${calendar}"
grep -q 'America/Los_Angeles' <<<"$calendar" || fail "timer is not America/Los_Angeles: ${calendar}"
if grep -Eq '0[2-7]:' <<<"$calendar"; then
    fail "timer fires inside the 02:15-07:55 PT window: ${calendar}"
fi
grep -q 'mc-image-prune.timer' "$README" || fail "README does not install the prune timer"
grep -q 'mc-image-prune' "$README" || fail "README does not document mc-image-prune"
grep -q 'image prune' "$README" || fail "README lock list omits image prune"
mc_help="$("${ROOT_DIR}/deploy/host/mc" help)"
grep -q 'mc image-prune' <<<"$mc_help" || fail "admin kit help is missing mc image-prune"

if ! readlink -f "$SCRIPT" >/dev/null 2>&1 \
    || ! command -v jq >/dev/null 2>&1 \
    || ! command -v flock >/dev/null 2>&1
then
    echo "Image prune checks passed (skipping behavior; need readlink -f, jq, and flock)"
    exit 0
fi

help_out="$(HOME="${HOME}" "$SCRIPT" --help)"
grep -q -- '--dry-run' <<<"$help_out" || fail "help does not mention --dry-run"
grep -q '336h' <<<"$help_out" || fail "help does not mention the 14 day cutoff"
if HOME="${HOME}" "$SCRIPT" --nope >/dev/null 2>&1; then
    fail "mc-image-prune accepted an unknown argument"
fi

WORK="$(mktemp -d)"
prune_home="${WORK}/home"
images_json="${WORK}/images.json"
ps_json="${WORK}/ps.json"
mkdir -p \
    "${prune_home}/.config/containers/systemd/minecraft-dad.container.d" \
    "${prune_home}/.local/state/mc-server-update" \
    "${prune_home}/.local/state/minecraft-dev" \
    "${WORK}/fakebin"

cat > "${prune_home}/.config/containers/systemd/minecraft-dev.container" <<'EOF'
[Container]
Image=ghcr.io/kevintcoughlin/minecraft-server:sha-current1
EOF
# The retired tag is only in a comment. Image= is the digest, not the tag.
cat > "${prune_home}/.config/containers/systemd/minecraft-dad.container" <<'EOF'
# previous pin ghcr.io/kevintcoughlin/mc-dad-server:sha-dadold was retired
[Container]
Image=ghcr.io/kevintcoughlin/mc-dad-server@sha256:digestdad4444
EOF
cat > "${prune_home}/.config/containers/systemd/minecraft-dad.container.d/10-world.conf" <<'EOF'
[Service]
ExecCondition=/usr/bin/true
EOF
cat > "${prune_home}/.local/state/mc-server-update/minecraft-dev.container.prev" <<'EOF'
[Container]
Image=ghcr.io/kevintcoughlin/minecraft-server:sha-prev20
EOF
# What mc-server-update really writes: tag@digest. The image it names was
# deployed before the updater gave each image a sha tag. It had only :main
# and lost it at the next pull, so it is dangling.
index_digest="$(printf 'd%.0s' {1..64})"
cat > "${prune_home}/.local/state/mc-server-update/minecraft-alt.container.prev" <<EOF
[Container]
Image=ghcr.io/kevintcoughlin/minecraft-server:sha-dangprev@sha256:${index_digest}
EOF
# Not a rollback pin. Scanning every state file would keep sha-old40.
cat > "${prune_home}/.local/state/mc-server-update/history" <<'EOF'
2026-01-01T00:00:00+00:00 old40 sha256:digestold40 ghcr.io/kevintcoughlin/minecraft-server:sha-old40
EOF
cat > "${prune_home}/.local/state/mc-server-update/notes.txt" <<'EOF'
Image=ghcr.io/kevintcoughlin/minecraft-server:sha-old40
EOF

now=$(date +%s)
day=86400
tagged=300000000
dangling_size=5000000
jq -n \
    --argjson now "$now" \
    --argjson day "$day" \
    --argjson tagged "$tagged" \
    --argjson dangling_size "$dangling_size" \
    '[
      {Id: "sha256:current1", Names: ["ghcr.io/kevintcoughlin/minecraft-server:sha-current1"],
        Digest: "sha256:digestcurrent", Created: ($now - $day), Size: $tagged, Containers: 1},
      {Id: "sha256:fresh3", Names: ["ghcr.io/example/fresh:new"],
        Created: ($now - 3 * $day), Size: $tagged},
      {Id: "sha256:mid16", Names: ["ghcr.io/kevintcoughlin/minecraft-server:sha-mid16"],
        Created: ($now - 15 * $day), Size: $tagged, Containers: 0},
      {Id: "sha256:prev20", Names: ["ghcr.io/kevintcoughlin/minecraft-server:sha-prev20"],
        Digest: "sha256:digestprev", Created: ($now - 20 * $day), Size: $tagged, Containers: 0},
      {Id: "sha256:old40", Names: ["ghcr.io/kevintcoughlin/minecraft-server:sha-old40"],
        Digest: "sha256:digestold40", CreatedAt: (($now - 40 * $day) | todateiso8601), Size: $tagged},
      {Id: "sha256:dad4444", Names: ["ghcr.io/kevintcoughlin/mc-dad-server:sha-dad4444"],
        Digest: "sha256:digestdad4444",
        RepoDigests: ["ghcr.io/kevintcoughlin/mc-dad-server@sha256:digestdad4444"],
        Created: ($now - 30 * $day), Size: $tagged, Containers: 0},
      {Id: "sha256:dadprev", Names: ["ghcr.io/kevintcoughlin/mc-dad-server:sha-dadprev"],
        Created: ($now - 45 * $day), Size: $tagged, Containers: 0},
      {Id: "sha256:dadold", Names: ["ghcr.io/kevintcoughlin/mc-dad-server:sha-dadold"],
        Created: ($now - 80 * $day), Size: $tagged, Containers: 0},
      {Id: "sha256:local1", Names: ["localhost/minecraft-server:local"],
        Created: ($now - 40 * $day), Size: $tagged, Containers: 0},
      {Id: "sha256:stopped1", Names: ["ghcr.io/example/tool:stopped"],
        Created: ($now - 40 * $day), Size: $tagged, Containers: 0},
      {Id: "sha256:counted1", Names: ["ghcr.io/example/counted:v1"],
        Created: ($now - 45 * $day), Size: $tagged, Containers: 2},
      # podman lists an image once per tag, each time with all its names.
      {Id: "sha256:orphan", Names: ["ghcr.io/library/orphan:old", "ghcr.io/library/orphan:older"],
        Created: (($now - 50 * $day) * 1000000000), Size: $tagged, Containers: 0},
      {Id: "sha256:orphan", Names: ["ghcr.io/library/orphan:old", "ghcr.io/library/orphan:older"],
        Created: (($now - 50 * $day) * 1000000000), Size: $tagged, Containers: 0},
      {Id: "sha256:dangling1", RepoTags: ["<none>:<none>"], Dangling: true,
        Created: ($now - 10 * $day), Size: $dangling_size, Containers: 0},
      {Id: "sha256:danguse", RepoTags: ["<none>:<none>"], Dangling: true,
        Created: ($now - 40 * $day), Size: 1111, Containers: 0},
      # For an untagged image podman lists only the digest of the platform
      # manifest. The pin holds the digest of the index, which is not here.
      {Id: "sha256:dangprev", Names: null, RepoDigests: [], Dangling: true,
        Digest: "sha256:platformdigestdangprev", Created: ($now - 25 * $day), Size: 2222, Containers: 0}
    ]' > "$images_json"

jq -n '[
  {Id: "c-dev", Image: "ghcr.io/kevintcoughlin/minecraft-server:sha-current1",
    ImageID: "sha256:current1", State: "running", Names: ["minecraft-dev"]},
  {Id: "c-stopped", Image: "sha256:stopped1", ImageID: "sha256:stopped1",
    State: "exited", Names: ["old-tool"]},
  {Id: "c-dang", Image: "sha256:danguse", ImageID: "sha256:danguse",
    State: "exited", Names: ["dangling-layer"]}
]' > "$ps_json"

cat > "${WORK}/fakebin/podman" <<'EOF'
#!/bin/bash
set -euo pipefail
printf '%s\n' "$*" >> "${FAKE_PODMAN_LOG:?}"
case "${1:-}" in
    images)
        case "$*" in
            # The index digest of the untagged rollback image. Real podman
            # finds an image by it although the listing does not show it.
            *"--filter digest=sha256:${FAKE_INDEX_DIGEST:?}"*) echo "sha256:dangprev" ;;
            *"--filter digest="*) ;;
            *) cat "${FAKE_PODMAN_IMAGES:?}" ;;
        esac
        ;;
    ps) cat "${FAKE_PODMAN_PS:?}" ;;
    image)
        case "${2:-}" in
            prune|rm) exit 0 ;;
            *) echo "unexpected podman image ${2:-}" >&2; exit 1 ;;
        esac
        ;;
    *)
        echo "unexpected podman ${1:-}" >&2
        exit 1
        ;;
esac
EOF
chmod 755 "${WORK}/fakebin/podman" "$SCRIPT"

run_prune() {
    local log=$1
    shift
    env -u MC_LOCK -u XDG_STATE_HOME \
        HOME="$prune_home" \
        PATH="${WORK}/fakebin:${PATH}" \
        FAKE_PODMAN_LOG="$log" \
        FAKE_PODMAN_IMAGES="$images_json" \
        FAKE_PODMAN_PS="$ps_json" \
        FAKE_INDEX_DIGEST="$index_digest" \
        "$SCRIPT" "$@"
}

lock_log="${WORK}/lock-podman.log"
: > "$lock_log"
lock_file="${prune_home}/.local/state/minecraft-dev/maintenance.lock"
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
rc=0
lock_out="$(run_prune "$lock_log" --dry-run)" || rc=$?
release_lock "$LOCK_HOLDER"
LOCK_HOLDER=""
[[ "$rc" -eq 0 ]] || fail "a held lock should exit 0, got ${rc}: ${lock_out}"
grep -q 'another maintenance job' <<<"$lock_out" || fail "a held lock should skip prune: ${lock_out}"
if [[ -s "$lock_log" ]]; then
    fail "a held lock still invoked podman: $(cat "$lock_log")"
fi

expect_bytes=$((tagged * 4 + dangling_size))
dry_log="${WORK}/dry-podman.log"
: > "$dry_log"
rc=0
dry_out="$(run_prune "$dry_log" --dry-run)" || rc=$?
[[ "$rc" -eq 0 ]] || fail "dry-run exited ${rc}: ${dry_out}"
grep -q "${expect_bytes} bytes" <<<"$dry_out" || fail "dry-run did not report ${expect_bytes} bytes: ${dry_out}"
grep -q 'nothing deleted' <<<"$dry_out" || fail "dry-run did not say nothing was deleted"
if grep -q 'removed ' <<<"$dry_out"; then
    fail "dry-run claimed an image was removed: ${dry_out}"
fi
grep -q '^images --format json$' "$dry_log" || fail "dry-run did not list images"
grep -q '^ps -a --format json$' "$dry_log" || fail "dry-run did not list containers"
if grep -E '^(image prune|image rm)' "$dry_log"; then
    fail "dry-run invoked a deleting podman command"
fi

would="$(grep 'would remove ' <<<"$dry_out" || true)"
[[ "$(grep -c 'would remove ' <<<"$dry_out")" -eq 5 ]] || fail "expected 5 removals: ${would}"
for keep in \
    sha-current1 sha-prev20 sha-dad4444 sha-dadprev \
    'fresh:new' 'localhost/minecraft-server' 'tool:stopped' 'counted:v1' \
    sha256:danguse sha256:dangprev
do
    if grep -F "$keep" <<<"$would"; then
        fail "dry-run would remove ${keep}"
    fi
done
for drop in sha-mid16 sha-old40 sha-dadold 'orphan:old' sha256:dangling1; do
    grep -F "$drop" <<<"$would" >/dev/null || fail "dry-run kept ${drop}: ${would}"
done
grep -F 'keeping ghcr.io/kevintcoughlin/minecraft-server:sha-prev20' <<<"$dry_out" >/dev/null \
    || fail "prev rollback image was not kept: ${dry_out}"
grep -F 'keeping ghcr.io/kevintcoughlin/mc-dad-server:sha-dadprev' <<<"$dry_out" >/dev/null \
    || fail "newest previous dad image was not kept: ${dry_out}"
grep -F 'keeping dangling (sha256:dangprev): rollback image' <<<"$dry_out" >/dev/null \
    || fail "untagged rollback image was not kept: ${dry_out}"

real_log="${WORK}/real-podman.log"
: > "$real_log"
rc=0
real_out="$(run_prune "$real_log")" || rc=$?
[[ "$rc" -eq 0 ]] || fail "prune exited ${rc}: ${real_out}"
grep -q "reclaimed ${expect_bytes} bytes" <<<"$real_out" || fail "prune did not report space freed: ${real_out}"
if grep -q 'would remove ' <<<"$real_out"; then
    fail "a real run logged a dry-run line: ${real_out}"
fi
if grep -E '^(image|system) prune' "$real_log"; then
    fail "real run blanket-pruned images"
fi
for id in sha256:mid16 sha256:old40 sha256:dadold sha256:orphan; do
    grep -F -x "image rm -f -- ${id}" "$real_log" >/dev/null || fail "did not remove ${id}"
    grep -F "removed ghcr.io/" <<<"$real_out" >/dev/null || fail "did not log removal of ${id}"
done
grep -F 'removed dangling (sha256:dangling1' <<<"$real_out" >/dev/null \
    || fail "dangling image was not logged: ${real_out}"
[[ "$(grep -c -F 'sha256:orphan' "$real_log")" == 1 ]] \
    || fail "an image with two tags was not removed exactly once: $(cat "$real_log")"
# No -f: podman then refuses an image a container has started using.
grep -F -x 'image rm -- sha256:dangling1' "$real_log" >/dev/null \
    || fail "dangling image was not removed with a plain image rm: $(cat "$real_log")"
for id in \
    sha256:current1 sha256:fresh3 sha256:prev20 sha256:dad4444 sha256:dadprev \
    sha256:local1 sha256:stopped1 sha256:counted1 sha256:danguse sha256:dangprev
do
    if grep -F -q "$id" < <(grep -F 'image rm' "$real_log"); then
        fail "removed a protected image ${id}"
    fi
done

echo "Image prune checks passed"
