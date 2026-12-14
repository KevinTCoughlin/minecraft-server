#!/usr/bin/env bash
# The bundled-plugin lock is well formed, and the entrypoint copies only jars.
# An existing config, arena file, and unrelated plugin jar on the data volume
# stay. An older jar of a baked plugin is removed so Paper does not load both.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck disable=SC1091 # lock helper lives in scripts/ and is shellchecked on its own
source "$ROOT_DIR/scripts/bundled-plugins-lib.sh"
ENTRYPOINT="${ROOT_DIR}/docker/entrypoint.sh"
LOCK="${ROOT_DIR}/docker/bundled-plugins.lock"

fail() {
    echo "FAIL: $*" >&2
    exit 1
}

lock_file="${LOCK}"
rp_version=$(lock_get "$lock_file" RPENGINE_VERSION)
rp_jar=$(lock_get "$lock_file" RPENGINE_JAR)
rp_url=$(lock_get "$lock_file" RPENGINE_URL)
rp_sha=$(lock_get "$lock_file" RPENGINE_SHA256)
pb_version=$(lock_get "$lock_file" RPE_PAINTBALL_VERSION)
pb_repo=$(lock_get "$lock_file" RPE_PAINTBALL_REPO)
pb_commit=$(lock_get "$lock_file" RPE_PAINTBALL_COMMIT)
globs=$(lock_get "$lock_file" REPLACE_GLOBS)

[[ "$rp_version" =~ ^[0-9]+(\.[0-9]+)*$ ]] || fail "RPENGINE_VERSION"
[[ "$rp_jar" == "RPEngine-${rp_version}.jar" ]] || fail "RPENGINE_JAR does not match the version"
[[ "$rp_url" == "https://github.com/resourcepack-ai/rp-engine/releases/download/v${rp_version}/${rp_jar}" ]] || fail "RPENGINE_URL"
[[ "$rp_sha" =~ ^[0-9a-f]{64}$ ]] || fail "RPENGINE_SHA256"
[[ "$pb_version" =~ ^[0-9]+(\.[0-9]+)*$ ]] || fail "RPE_PAINTBALL_VERSION"
[[ "$pb_repo" == "https://github.com/KevinTCoughlin/rpe-paintball.git" ]] || fail "RPE_PAINTBALL_REPO"
[[ "$pb_commit" =~ ^[0-9a-f]{40}$ ]] || fail "RPE_PAINTBALL_COMMIT"
temurin_url=$(lock_get "$lock_file" TEMURIN_21_URL)
temurin_sha=$(lock_get "$lock_file" TEMURIN_21_SHA256)
[[ "$temurin_url" == https://github.com/adoptium/temurin21-binaries/releases/download/* ]] || fail "TEMURIN_21_URL"
[[ "$temurin_sha" =~ ^[0-9a-f]{64}$ ]] || fail "TEMURIN_21_SHA256"
printf '%s\n' "$globs" | tr ' ' '\n' | while IFS= read -r glob; do
    [[ -z "$glob" ]] && continue
    [[ "$glob" =~ ^[A-Za-z0-9._*-]+\.jar$ ]] || fail "bad replace glob: ${glob}"
done
echo "ok lock"

WORK=$(mktemp -d "${TMPDIR:-/tmp}/bundled-plugins.XXXXXX")
EP_PID=""
cleanup() {
    if [[ -n "$EP_PID" ]]; then
        kill -KILL "$EP_PID" 2>/dev/null || true
        wait "$EP_PID" 2>/dev/null || true
    fi
    rm -rf "$WORK"
    rm -rf \
        /tmp/minecraft-console \
        /tmp/minecraft-server-ready \
        /tmp/minecraft-stop-requested \
        /tmp/minecraft-stop-once \
        /tmp/minecraft-stop-once.retry
}
trap cleanup EXIT

home="${WORK}/opt"
data="${WORK}/data"
mkdir -p \
    "$home/bin" \
    "$home/plugins" \
    "$home/defaults/config" \
    "$data/plugins/RPEngine" \
    "$data/plugins/RPEPaintball" \
    "$data/config"

cat >"$home/jvm-opts.sh" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' '-Dmc.test=1'
EOF
chmod 755 "$home/jvm-opts.sh"

cat >"$home/bin/java" <<'EOF'
#!/usr/bin/env bash
mkdir -p logs
printf '%s\n' 'Done (0.1s)! For help, type "help"' >> logs/latest.log
exit 0
EOF
chmod 755 "$home/bin/java"

printf 'new-engine\n' > "$home/plugins/RPEngine-${rp_version}.jar"
printf 'new-paintball\n' > "$home/plugins/RPE-paintball-${pb_version}.jar"
printf 'blackjack\n' > "$home/plugins/blackjack-plugin-1.0.0.jar"
printf '%s\n' "$globs" | tr ' ' '\n' > "$home/plugins/.bundled-replace"

printf 'old-engine\n' > "$data/plugins/RPEngine-0.2.3.jar"
printf 'stale-same-name\n' > "$data/plugins/RPEngine-${rp_version}.jar"
printf 'old-paintball\n' > "$data/plugins/RPE-paintball-0.5.1.jar"
printf 'old-named\n' > "$data/plugins/RPEPaintball.jar"
printf 'deathban\n' > "$data/plugins/DeathBanPro-1.2.3.jar"
printf 'chunky\n' > "$data/plugins/Chunky-Paper-1.5.66.jar"
printf 'keep-this-config\n' > "$data/plugins/RPEngine/config.yml"
printf 'keep-this-arena\n' > "$data/plugins/RPEPaintball/arenas.yml"
printf 'motd=keep-me\n' > "$data/server.properties"
printf 'keep-bukkit\n' > "$data/bukkit.yml"
printf 'keep-spigot\n' > "$data/spigot.yml"
printf 'keep-paper\n' > "$data/config/paper-global.yml"
printf 'motd=from-image\n' > "$home/defaults/server.properties"
printf 'bukkit-from-image\n' > "$home/defaults/bukkit.yml"
printf 'spigot-from-image\n' > "$home/defaults/spigot.yml"
printf 'paper-from-image\n' > "$home/defaults/config/paper-global.yml"

PATH="${home}/bin:${PATH}" \
    MC_ENTRY_HOME="$home" \
    MC_ENTRY_DATA_DIR="$data" \
    "$ENTRYPOINT" >"$WORK/stdout" 2>"$WORK/stderr" &
EP_PID=$!

status=0
for _ in $(seq 1 50); do
    if ! kill -0 "$EP_PID" 2>/dev/null; then
        break
    fi
    sleep 0.1
done
if kill -0 "$EP_PID" 2>/dev/null; then
    cat "$WORK/stdout" >&2 || true
    cat "$WORK/stderr" >&2 || true
    fail "entrypoint did not exit"
fi
wait "$EP_PID" || status=$?
EP_PID=""
if [[ "$status" -ne 0 ]]; then
    cat "$WORK/stdout" >&2 || true
    cat "$WORK/stderr" >&2 || true
    fail "entrypoint exited ${status}"
fi

[[ "$(cat "$data/plugins/RPEngine-${rp_version}.jar")" == "new-engine" ]] || fail "baked RPEngine jar was not copied"
[[ "$(cat "$data/plugins/RPE-paintball-${pb_version}.jar")" == "new-paintball" ]] || fail "baked paintball jar was not copied"
[[ "$(cat "$data/plugins/blackjack-plugin-1.0.0.jar")" == "blackjack" ]] || fail "first-party jar was not copied"
[[ ! -e "$data/plugins/RPEngine-0.2.3.jar" ]] || fail "old RPEngine jar was kept"
[[ ! -e "$data/plugins/RPE-paintball-0.5.1.jar" ]] || fail "old paintball jar was kept"
[[ ! -e "$data/plugins/RPEPaintball.jar" ]] || fail "hand-named paintball jar was kept"
[[ "$(cat "$data/plugins/DeathBanPro-1.2.3.jar")" == "deathban" ]] || fail "DeathBanPro jar changed"
[[ "$(cat "$data/plugins/Chunky-Paper-1.5.66.jar")" == "chunky" ]] || fail "Chunky jar changed"
[[ "$(cat "$data/plugins/RPEngine/config.yml")" == "keep-this-config" ]] || fail "RPEngine config was overwritten"
[[ "$(cat "$data/plugins/RPEPaintball/arenas.yml")" == "keep-this-arena" ]] || fail "paintball arenas were overwritten"
[[ "$(cat "$data/server.properties")" == "motd=keep-me" ]] || fail "server.properties was overwritten"
[[ "$(cat "$data/bukkit.yml")" == "keep-bukkit" ]] || fail "bukkit.yml was overwritten"
[[ "$(cat "$data/spigot.yml")" == "keep-spigot" ]] || fail "spigot.yml was overwritten"
[[ "$(cat "$data/config/paper-global.yml")" == "keep-paper" ]] || fail "paper-global.yml was overwritten"
[[ ! -e "$data/plugins/.bundled-replace" ]] || fail "replace manifest was copied onto the volume"

echo "ok volume keeps configs and replaces stale jars"
