#!/usr/bin/env bash
# Regression checks for mc-image-prune Quadlet/prev Image= key parsing and
# empty directory handling. Stubs flock and podman so it runs on macOS and Linux.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCRIPT="${ROOT_DIR}/deploy/bin/mc-image-prune"
WORK=""

cleanup() {
    if [[ -n "$WORK" ]]; then
        rm -rf "$WORK"
    fi
}
trap cleanup EXIT

fail() {
    echo "image-prune-keys: $*" >&2
    exit 1
}

if ! readlink -f "$SCRIPT" >/dev/null 2>&1 || ! command -v jq >/dev/null 2>&1; then
    echo "Image prune key checks skipped (need readlink -f and jq)"
    exit 0
fi

WORK="$(mktemp -d)"
home="${WORK}/home"
images_json="${WORK}/images.json"
ps_json="${WORK}/ps.json"
mkdir -p \
    "${home}/.config/containers/systemd" \
    "${home}/.local/state/mc-server-update" \
    "${home}/.local/state/minecraft-dev" \
    "${WORK}/fakebin"

cat > "${home}/.config/containers/systemd/minecraft-dev.container" <<'EOF'
[Container]
Image=ghcr.io/kevintcoughlin/minecraft-server:sha-current1
  # Image=ghcr.io/kevintcoughlin/minecraft-server:sha-commented
  OldImage=ghcr.io/kevintcoughlin/minecraft-server:sha-otherkey
  Environment=OLD_Image=ghcr.io/kevintcoughlin/minecraft-server:sha-envkey
  Image = ghcr.io/kevintcoughlin/mc-dad-server:sha-spaced
EOF
cat > "${home}/.local/state/mc-server-update/minecraft-dev.container.prev" <<'EOF'
[Container]
Image=ghcr.io/kevintcoughlin/minecraft-server:sha-prev1
  # Image=ghcr.io/kevintcoughlin/minecraft-server:sha-prevcomment
EOF
# A second .prev pin in the same repository (e.g. another world) must also be kept.
cat > "${home}/.local/state/mc-server-update/minecraft-second.container.prev" <<'EOF'
[Container]
Image=ghcr.io/kevintcoughlin/minecraft-server:sha-prev2
EOF

now=$(date +%s)
day=86400
jq -n --argjson now "$now" --argjson day "$day" '[
  {Id: "sha256:current1", Names: ["ghcr.io/kevintcoughlin/minecraft-server:sha-current1"],
    Created: ($now - $day), Size: 1000, Containers: 1},
  {Id: "sha256:prev1", Names: ["ghcr.io/kevintcoughlin/minecraft-server:sha-prev1"],
    Created: ($now - 20 * $day), Size: 1000, Containers: 0},
  {Id: "sha256:prev2", Names: ["ghcr.io/kevintcoughlin/minecraft-server:sha-prev2"],
    Created: ($now - 30 * $day), Size: 1000, Containers: 0},
  {Id: "sha256:commented", Names: ["ghcr.io/kevintcoughlin/minecraft-server:sha-commented"],
    Created: ($now - 40 * $day), Size: 1000, Containers: 0},
  {Id: "sha256:otherkey", Names: ["ghcr.io/kevintcoughlin/minecraft-server:sha-otherkey"],
    Created: ($now - 41 * $day), Size: 1000, Containers: 0},
  {Id: "sha256:envkey", Names: ["ghcr.io/kevintcoughlin/minecraft-server:sha-envkey"],
    Created: ($now - 42 * $day), Size: 1000, Containers: 0},
  {Id: "sha256:prevcomment", Names: ["ghcr.io/kevintcoughlin/minecraft-server:sha-prevcomment"],
    Created: ($now - 18 * $day), Size: 1000, Containers: 0},
  {Id: "sha256:spaced", Names: ["ghcr.io/kevintcoughlin/mc-dad-server:sha-spaced"],
    Created: ($now - 44 * $day), Size: 1000, Containers: 0}
]' > "$images_json"
echo '[]' > "$ps_json"

cat > "${WORK}/fakebin/flock" <<'FAKE'
#!/bin/bash
exit 0
FAKE
cat > "${WORK}/fakebin/podman" <<'FAKE'
#!/bin/bash
set -euo pipefail
case "${1:-}" in
    images)
        case "$*" in
            *"--filter digest="*) ;;
            *) cat "${FAKE_PODMAN_IMAGES:?}" ;;
        esac
        ;;
    ps) cat "${FAKE_PODMAN_PS:?}" ;;
    *) echo "unexpected podman $*" >&2; exit 1 ;;
esac
FAKE
chmod 755 "${WORK}/fakebin/flock" "${WORK}/fakebin/podman"

out="$(env -u MC_LOCK -u XDG_STATE_HOME \
    HOME="$home" PATH="${WORK}/fakebin:${PATH}" \
    FAKE_PODMAN_IMAGES="$images_json" FAKE_PODMAN_PS="$ps_json" \
    "$SCRIPT" --dry-run 2>&1)"

would="$(grep 'would remove ' <<<"$out" || true)"
for drop in sha-commented sha-otherkey sha-envkey sha-prevcomment; do
    grep -F "$drop" <<<"$would" >/dev/null \
        || fail "non-Image= or commented line protected ${drop} from pruning: ${out}"
done
for keep in sha-current1 sha-prev1 sha-prev2 sha-spaced; do
    if grep -F "$keep" <<<"$would" >/dev/null; then
        fail "active/rollback Image= reference ${keep} was scheduled for removal: ${out}"
    fi
done

# Empty Quadlet and state directories must not fail with unbound variable under set -u.
empty_home="${WORK}/empty-home"
mkdir -p "${empty_home}"
empty_out="$(env -u MC_LOCK -u XDG_STATE_HOME \
    HOME="$empty_home" PATH="${WORK}/fakebin:${PATH}" \
    FAKE_PODMAN_IMAGES="$images_json" FAKE_PODMAN_PS="$ps_json" \
    "$SCRIPT" --dry-run 2>&1)"
grep -q 'DRY RUN:' <<<"$empty_out" \
    || fail "empty Quadlet/state directories did not complete dry-run: ${empty_out}"

echo "Image prune key checks passed"
