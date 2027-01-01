#!/usr/bin/env bash
# Checks for the Quadlet deploy scripts: syntax, world selection, and the
# offsite pin. Nothing here starts Podman, talks to GitHub, or reboots a host.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORK=""

cleanup() {
    if [[ -n "$WORK" ]]; then
        rm -rf "$WORK"
    fi
}
trap cleanup EXIT

fail() {
    echo "deploy: $*" >&2
    exit 1
}

bash_scripts() {
    local f
    while IFS= read -r f; do
        case "$f" in
            *.sh) printf '%s\n' "$f" ;;
            *)
                if grep -q bash < <(head -n 1 "$f"); then
                    printf '%s\n' "$f"
                fi
                ;;
        esac
    done < <(find "${ROOT_DIR}/deploy" -type f | sort)
}

while IFS= read -r script; do
    bash -n "$script"
done < <(bash_scripts)
bash -n "${ROOT_DIR}/deploy/host/update-motd.d/50-mc-dev"

if command -v shellcheck >/dev/null 2>&1; then
    while IFS= read -r script; do
        shellcheck -s bash "$script"
    done < <(bash_scripts)
    shellcheck -s sh "${ROOT_DIR}/deploy/host/update-motd.d/50-mc-dev"
    shellcheck -s bash "${ROOT_DIR}/ops/offsite/bin/mc-offsite" "${ROOT_DIR}/ops/reboot/mc-rcon"
fi

"${ROOT_DIR}/tests/image-prune.sh"
"${ROOT_DIR}/tests/image-prune-keys.sh"
"${ROOT_DIR}/tests/backup.sh"
"${ROOT_DIR}/tests/restore-test.sh"
"${ROOT_DIR}/tests/idle-player-count.sh"
"${ROOT_DIR}/tests/chunky-idle.sh"
"${ROOT_DIR}/tests/server-update-tags.sh"
"${ROOT_DIR}/tests/server-update-rollback.sh"
"${ROOT_DIR}/tests/server-update-checks.sh"
"${ROOT_DIR}/tests/plugin-update.sh"

lib="${ROOT_DIR}/ops/offsite/bin/mc-lib.sh"
[[ -L "$lib" ]] || fail "ops/offsite/bin/mc-lib.sh should be a symlink to the deploy library"
resolved="$(readlink -f "$lib")"
[[ "$resolved" == "${ROOT_DIR}/deploy/bin/mc-lib.sh" ]] || fail "mc-lib.sh resolves to ${resolved}"

git -C "$ROOT_DIR" check-ignore -q deploy/world/dev.env || fail "deploy/world/dev.env is not gitignored"
git -C "$ROOT_DIR" check-ignore -q deploy/world/dad.env || fail "deploy/world/dad.env is not gitignored"
git -C "$ROOT_DIR" check-ignore -q deploy/bedrock/bedrock.env || fail "deploy/bedrock/bedrock.env is not gitignored"
if git -C "$ROOT_DIR" check-ignore -q deploy/world/dev.env.example; then
    fail "dev.env.example should stay tracked"
fi
if git -C "$ROOT_DIR" check-ignore -q deploy/world/dad.env.example; then
    fail "dad.env.example should stay tracked"
fi
if git -C "$ROOT_DIR" check-ignore -q deploy/bedrock/bedrock.env.example; then
    fail "bedrock.env.example should stay tracked"
fi
git -C "$ROOT_DIR" check-ignore -q packs/example.mcaddon || fail ".mcaddon files should be gitignored"
git -C "$ROOT_DIR" check-ignore -q packs/example.mcpack || fail ".mcpack files should be gitignored"

quadlet="${ROOT_DIR}/deploy/quadlet/minecraft-bedrock.container"
grep -q '^ContainerName=minecraft-bedrock$' "$quadlet" || fail "bedrock Quadlet is missing ContainerName"
grep -q -E '^Image=docker\.io/itzg/minecraft-bedrock-server:[0-9.]+@sha256:[0-9a-f]{64}$' "$quadlet" || fail "bedrock Quadlet image is not pinned by release tag and digest"
grep -q '^PublishPort=19133:19133/tcp$' "$quadlet" || fail "bedrock Quadlet is missing 19133/tcp"
grep -q '^PublishPort=19133:19133/udp$' "$quadlet" || fail "bedrock Quadlet is missing 19133/udp"
grep -q '^PublishPort=19140-19155:19140-19155/udp$' "$quadlet" || fail "bedrock Quadlet is missing the NetherNet UDP range"
grep -q '^Environment=TRANSPORT=nethernet$' "$quadlet" || fail "bedrock Quadlet is not on NetherNet"
grep -q '^Environment=DIFFICULTY=peaceful$' "$quadlet" || fail "bedrock Quadlet difficulty is not peaceful"
grep -q '^DIFFICULTY=peaceful$' "${ROOT_DIR}/deploy/bedrock/bedrock.env.example" \
    || fail "bedrock.env.example does not default DIFFICULTY to peaceful"
grep -q '^EnvironmentFile=%h/.config/minecraft-bedrock/bedrock.env$' "$quadlet" \
    || fail "bedrock Quadlet does not load bedrock.env"
grep -q '^PodmanArgs=--memory=768m --oom-score-adj=600$' "$quadlet" \
    || fail "bedrock Quadlet memory or OOM score is wrong"
grep -q "HealthCmd=bash -c 'echo > /dev/tcp/127.0.0.1/19133'" "$quadlet" \
    || fail "bedrock Quadlet health check is wrong"
grep -q 'minecraft-bedrock' "${ROOT_DIR}/deploy/bin/mc-world" \
    || fail "mc-world does not mention the bedrock sidecar"
grep -q "grep -vx 'minecraft-bedrock'" "${ROOT_DIR}/deploy/bin/mc-world" \
    || fail "mc-world still treats minecraft-bedrock as a Paper swap container"

# Tracked deploy files: no real password, private key, or non-loopback address.
# The install snippet uses RCON_PASSWORD=%s as a printf placeholder.
secrets="$(grep -RInE \
    'RCON_PASSWORD=[A-Za-z0-9/+]{8,}|BEGIN (OPENSSH|RSA |OPENSSH )?PRIVATE|([0-9]{1,3}\.){3}[0-9]{1,3}' \
    "${ROOT_DIR}/deploy" || true)"
if [[ -n "$secrets" ]]; then
    filtered="$(printf '%s\n' "$secrets" | grep -vE '127\.0\.0\.1|0\.0\.0\.0' || true)"
    if [[ -n "$filtered" ]]; then
        printf '%s\n' "$filtered" >&2
        fail "deploy tree has a secret-like line"
    fi
fi

# Help and the bad-tag path do not need a user session. readlink -f is required
# by every script that sources mc-lib.sh.
if ! readlink -f "${ROOT_DIR}/deploy/bin/mc-world" >/dev/null 2>&1; then
    echo "Deploy script checks passed (readlink -f unavailable; skipped behavior checks)"
    exit 0
fi

WORK="$(mktemp -d)"
home="${WORK}/home"
mkdir -p "${home}/.config/mc-world" "${home}/.local/state/mc-world" "${home}/.local/bin"
cp "${ROOT_DIR}/deploy/world/dev.env.example" "${home}/.config/mc-world/dev.env"
cp "${ROOT_DIR}/deploy/world/dad.env.example" "${home}/.config/mc-world/dad.env"
printf '%s\n' dev > "${home}/.local/state/mc-world/active"
cat > "${home}/.local/bin/mc-players" <<'EOF'
#!/bin/bash
printf '%s\n' "humans=0"
EOF
chmod 755 "${home}/.local/bin/mc-players"

source_lib() {
    HOME="$home" MC_BIN="${home}/.local/bin" bash -c '
        source "$1"
        printf "%s\n" "$MC_WORLD" "$MC_UNIT" "$MC_BACKUP_DIR" "${MC_CHUNKY:-}" "${MC_UPDATES:-}"
    ' _ "$1"
}

dev_out="$(source_lib "${ROOT_DIR}/deploy/bin/mc-lib.sh")"
dev_world="$(sed -n '1p' <<<"$dev_out")"
dev_unit="$(sed -n '2p' <<<"$dev_out")"
dev_backup="$(sed -n '3p' <<<"$dev_out")"
dev_chunky="$(sed -n '4p' <<<"$dev_out")"
[[ "$dev_world" == "dev" ]] || fail "active world was ${dev_world}"
[[ "$dev_unit" == "minecraft-dev.service" ]] || fail "dev unit was ${dev_unit}"
[[ "$dev_backup" == "${home}/backups/minecraft" ]] || fail "dev backup dir was ${dev_backup}"
[[ "$dev_chunky" == "1" ]] || fail "dev Chunky flag was ${dev_chunky}"

preset="$(HOME="$home" MC_BACKUP_DIR="${WORK}/preset" MC_UNIT="unit.test" \
    bash -c 'source "$1"; printf "%s %s\n" "$MC_BACKUP_DIR" "$MC_UNIT"' _ \
    "${ROOT_DIR}/deploy/bin/mc-lib.sh")"
[[ "$preset" == "${WORK}/preset unit.test" ]] || fail "exported MC_* did not win: ${preset}"

printf '%s\n' dad > "${home}/.local/state/mc-world/active"
dad_out="$(source_lib "${ROOT_DIR}/deploy/bin/mc-lib.sh")"
dad_unit="$(sed -n '2p' <<<"$dad_out")"
dad_backup="$(sed -n '3p' <<<"$dad_out")"
dad_updates="$(sed -n '5p' <<<"$dad_out")"
[[ "$dad_unit" == "minecraft-dad.service" ]] || fail "dad unit was ${dad_unit}"
[[ "$dad_backup" == "${home}/backups/minecraft-dad" ]] || fail "dad backup dir was ${dad_backup}"
[[ "$dad_updates" == "0" ]] || fail "dad updates flag was ${dad_updates}"

# mc-offsite pins dev even when dad is the active world.
trace="$(HOME="$home" MC_BIN="${home}/.local/bin" OFFSITE_TARGET=none \
    bash -x "${ROOT_DIR}/ops/offsite/bin/mc-offsite" 2>&1 >/dev/null || true)"
grep -F "MC_BACKUP_DIR=${home}/backups/minecraft" <<<"$trace" >/dev/null \
    || fail "offsite did not stay on the dev backup dir while dad is active"
if grep -F "MC_BACKUP_DIR=${home}/backups/minecraft-dad" <<<"$trace" >/dev/null; then
    fail "offsite followed the dad backup dir"
fi

follow="$(HOME="$home" MC_OFFSITE_FOLLOW_WORLD=1 MC_WORLD=dev MC_BIN="${home}/.local/bin" \
    OFFSITE_TARGET=none bash -x "${ROOT_DIR}/ops/offsite/bin/mc-offsite" 2>&1 >/dev/null || true)"
grep -F "MC_BACKUP_DIR=${home}/backups/minecraft-dad" <<<"$follow" >/dev/null \
    || fail "MC_OFFSITE_FOLLOW_WORLD=1 did not follow dad"

printf '%s\n' dev > "${home}/.local/state/mc-world/active"
help_out="$(HOME="$home" "${ROOT_DIR}/deploy/bin/mc-server-update" --help)"
grep -q 'mc-server-update' <<<"$help_out" || fail "server update help was empty"
plugin_help="$(HOME="$home" "${ROOT_DIR}/deploy/bin/mc-plugin-update" --help)"
grep -q 'DeathBanPro' <<<"$plugin_help" || fail "plugin update help was empty"
chunky_help="$(HOME="$home" "${ROOT_DIR}/deploy/bin/mc-chunky-idle" --help)"
grep -q 'mc-chunky-idle' <<<"$chunky_help" || fail "chunky help was empty"

if HOME="$home" "${ROOT_DIR}/deploy/bin/mc-backup" --tag 'BAD TAG' >/dev/null 2>&1; then
    fail "mc-backup accepted a bad tag"
fi

if HOME="$home" "${ROOT_DIR}/deploy/bin/mc-world" is-active dev; then
    :
else
    fail "dev should be the active world"
fi
if HOME="$home" "${ROOT_DIR}/deploy/bin/mc-world" is-active dad; then
    fail "dad was reported active while the state file says dev"
fi

mc_help="$("${ROOT_DIR}/deploy/host/mc" help)"
grep -q 'mc offsite' <<<"$mc_help" || fail "admin kit help is missing mc offsite"
grep -q 'mc world' <<<"$mc_help" || fail "admin kit help is missing mc world"

grep -q 'Environment=MC_WORLD=dev' "${ROOT_DIR}/ops/offsite/systemd/mc-offsite.service" \
    || fail "offsite unit does not pin MC_WORLD=dev"
if [[ -n "$(find "${ROOT_DIR}/deploy" \( -name 'mc-r2-*' -o -name 'mc-rcon' -o -name 'mc-players' \) -print -quit)" ]]; then
    fail "deploy tree contains a script that ops/ already owns"
fi

echo "Deploy script checks passed"
