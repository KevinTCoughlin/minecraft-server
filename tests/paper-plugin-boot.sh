#!/usr/bin/env bash
# Boot one Paper build in a scratch directory with the first-party plugin jars.
# It passes when every plugin enables, the server logs "Done (", and a console
# "stop" exits 0. The jar comes from Paper's Fill API and its SHA-256 is checked.
#
#   ./gradlew build
#   tests/paper-plugin-boot.sh
#
# With no settings that is the build in server/.paper-version. To try the
# plugins on another build, name it. Paper 26.4 build 62 is an ALPHA build:
#
#   MC_VERSION=26.4 PAPER_BUILD=62 BUNDLED_PLUGINS=0 \
#     PAPER_SHA256=3d8c1dca473016be9adbb909be6554d2d5261bd0e00464e8270dddf84dc6fcd1 \
#     tests/paper-plugin-boot.sh
#
# The pinned RPEngine build still calls Server.spigot().getConfig() in
# behindProxy, which threw NoSuchMethodError on that alpha build for 0.3.6,
# so the 26.4 command leaves the bundled jars out. With no BUNDLED_PLUGINS
# set, the 26.3 boot includes them. DISABLED_PLUGINS is separate: it omits
# named jars from this boot and requires that those plugins do not enable.
# CI leaves it unset. BUNDLED_PLUGINS=0 still skips the RPEngine build when
# DISABLED_PLUGINS is also set; a name that is not in the boot is a warning.
#
# The server runs in a new, empty directory with a flat world, on a loopback
# port, with RCON and query off. Nothing under server/ is written. Only
# server/.paper-version is read.
#
# Arguments: plugin jars. Default: plugins/*/build/libs/*.jar without -slim.
#
# Environment:
#   MC_VERSION, PAPER_BUILD  Paper build to boot. Default: server/.paper-version.
#   PAPER_SHA256      SHA-256 the jar must have. Default: the one Fill publishes.
#   EXPECTED_PLUGINS  Plugin names that must enable.
#                     Default: "BlackjackPlugin ExamplePlugin FartPlugin PaintballAutoJoin ArenaAnnouncer".
#   BUNDLED_PLUGINS   1 (default) also builds RPEngine and RPE Paintball from
#                     docker/bundled-plugins.lock, and requires both to
#                     enable. ArenaAnnouncer must hook the paintball events,
#                     and PaintballAutoJoin must log that both plugins are
#                     installed. RPEngine's Gradle 8.10.2 needs JDK 21
#                     (JAVA21_HOME when the current JVM is 25). Paintball
#                     compiles against that jar. 0 skips that build and
#                     those checks.
#   DISABLED_PLUGINS  Comma or space separated plugin names or jar basenames
#                     to leave out of this boot (case-insensitive). Each
#                     excluded plugin must not enable. A name that is not
#                     among the jars in this boot, including RPEngine when
#                     BUNDLED_PLUGINS=0, is a warning and does not fail.
#                     Unset boots every jar.
#   BOOT_DIR          Scratch directory. It must be empty or not exist, and is
#                     kept. Default: a temporary directory, removed on exit.
#   SERVER_PORT       Loopback port. Default: a random port from 20000 to 39999.
#   MAX_RAM           Java heap (default 1G).
#   STARTUP_TIMEOUT   Seconds to wait for "Done (" (default 300).
#   STOP_TIMEOUT      Seconds to wait for the server to exit (default 90).
#   JAVA_HOME         Java to use. Paper 26.x needs Java 25.
#   PAPER_USER_AGENT  User-Agent sent to the Fill API.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck disable=SC1091 # helpers live in scripts/ and are shellchecked on their own
source "$ROOT_DIR/scripts/bundled-plugins-lib.sh"
# shellcheck disable=SC1091
source "$ROOT_DIR/scripts/disabled-plugins.sh"
API_URL="https://fill.papermc.io/v3"
API_ORIGIN="https://fill.papermc.io"
USER_AGENT="${PAPER_USER_AGENT:-minecraft-server-plugin-boot/1.0 (https://github.com/KevinTCoughlin/minecraft-server)}"
EXPECTED_PLUGINS="${EXPECTED_PLUGINS:-BlackjackPlugin ExamplePlugin FartPlugin PaintballAutoJoin ArenaAnnouncer}"
BUNDLED_PLUGINS="${BUNDLED_PLUGINS:-1}"
SERVER_PORT="${SERVER_PORT:-$((20000 + RANDOM % 20000))}"
MAX_RAM="${MAX_RAM:-1G}"
STARTUP_TIMEOUT="${STARTUP_TIMEOUT:-300}"
STOP_TIMEOUT="${STOP_TIMEOUT:-90}"
SHUTDOWN_LINES='Stopping server|Stopping the server|Saving players|Saving worlds|All dimensions are saved'

die() {
    echo "$*" >&2
    exit 1
}

for tool in curl jq; do
    command -v "$tool" >/dev/null 2>&1 || die "$tool is required"
done

sha256_of() {
    if command -v sha256sum >/dev/null 2>&1; then
        sha256sum "$1" | awk '{print $1}'
    elif command -v shasum >/dev/null 2>&1; then
        shasum -a 256 "$1" | awk '{print $1}'
    else
        die "SHA-256 verification requires sha256sum or shasum"
    fi
}

# The build to boot. Both halves default to the tracked pin, so naming a
# version without a build is an error and not a guess.
TRACKED=""
if [[ -s "$ROOT_DIR/server/.paper-version" ]]; then
    TRACKED=$(<"$ROOT_DIR/server/.paper-version")
fi
if [[ -z "${MC_VERSION:-}" && -z "${PAPER_BUILD:-}" ]]; then
    [[ "$TRACKED" == *-* ]] || die "server/.paper-version is missing. Set MC_VERSION and PAPER_BUILD."
    MC_VERSION="${TRACKED%-*}"
    PAPER_BUILD="${TRACKED##*-}"
fi
[[ -n "${MC_VERSION:-}" && -n "${PAPER_BUILD:-}" ]] || die "Set MC_VERSION and PAPER_BUILD together."
[[ "$MC_VERSION" =~ ^[0-9A-Za-z.-]+$ ]] || die "MC_VERSION is not a Paper version: $MC_VERSION"
[[ "$PAPER_BUILD" =~ ^[0-9]+$ ]] || die "PAPER_BUILD is not a build number: $PAPER_BUILD"
[[ "$SERVER_PORT" =~ ^[0-9]+$ ]] || die "SERVER_PORT is not a port: $SERVER_PORT"
PAPER_SHA256="${PAPER_SHA256:-}"

# Plugin jars.
JARS=()
if [[ $# -gt 0 ]]; then
    JARS=("$@")
else
    while IFS= read -r jar; do
        JARS+=("$jar")
    done < <(find "$ROOT_DIR/plugins" -path '*/build/libs/*.jar' ! -name '*-slim.jar' | sort)
fi
[[ ${#JARS[@]} -gt 0 ]] || die "No plugin jars found. Run ./gradlew build first."
if [[ "$BUNDLED_PLUGINS" != "0" && "$BUNDLED_PLUGINS" != "1" ]]; then
    die "BUNDLED_PLUGINS must be 0 or 1"
fi
if [[ "$BUNDLED_PLUGINS" == "1" ]]; then
    bundled_dir="${BUNDLED_PLUGINS_DIR:-$ROOT_DIR/build/bundled-plugins}"
    "$ROOT_DIR/scripts/fetch-bundled-plugins.sh" --out "$bundled_dir"
    while IFS= read -r jar; do
        JARS+=("$jar")
    done < <(find "$bundled_dir" -maxdepth 1 -type f -name '*.jar' | sort)
fi
for jar in "${JARS[@]}"; do
    [[ -s "$jar" ]] || die "Plugin jar not found: $jar"
done

# DISABLED_PLUGINS drops jars from this boot. BUNDLED_PLUGINS=0 has already
# left RPEngine and RPE Paintball out of JARS, so naming them here warns
# and the first-party jars still boot.
ACTIVE_JARS=()
DISABLED_JARS=()
for jar in "${JARS[@]}"; do
    if plugin_jar_disabled "$jar"; then
        DISABLED_JARS+=("$jar")
        echo "DISABLED_PLUGINS: not booting $(basename "$jar")"
    else
        ACTIVE_JARS+=("$jar")
    fi
done
if [[ -n "${DISABLED_PLUGINS:-}" ]]; then
    disabled_plugins_warn_unknown "${JARS[@]}"
fi
if [[ ${#ACTIVE_JARS[@]} -eq 0 ]]; then
    die "DISABLED_PLUGINS excluded every plugin jar"
fi
JARS=("${ACTIVE_JARS[@]}")

# True when a disabled jar's name matches this Bukkit or bundle name.
name_was_disabled() {
    local name="$1"
    local jar
    [[ ${#DISABLED_JARS[@]} -gt 0 ]] || return 1
    for jar in "${DISABLED_JARS[@]}"; do
        if plugin_token_matches "$name" "${jar##*/}"; then
            return 0
        fi
    done
    return 1
}

# Java.
if [[ -n "${JAVA_HOME:-}" && -x "$JAVA_HOME/bin/java" ]]; then
    JAVA_CMD="$JAVA_HOME/bin/java"
else
    JAVA_CMD="java"
fi
command -v "$JAVA_CMD" >/dev/null 2>&1 || die "Java not found. Paper 26.x needs Java 25."
JAVA_VERSION=$("$JAVA_CMD" -version 2>&1 | head -n1 | cut -d'"' -f2 | cut -d'.' -f1)
if [[ "$MC_VERSION" == 26.* && "$JAVA_VERSION" =~ ^[0-9]+$ && "$JAVA_VERSION" -lt 25 ]]; then
    die "Paper ${MC_VERSION} needs Java 25. Found Java ${JAVA_VERSION}."
fi

# Scratch directory.
KEEP_DIR=1
if [[ -z "${BOOT_DIR:-}" ]]; then
    BOOT_DIR=$(mktemp -d "${TMPDIR:-/tmp}/paper-plugin-boot.XXXXXX")
    KEEP_DIR=0
else
    mkdir -p "$BOOT_DIR"
    if [[ -n "$(ls -A "$BOOT_DIR")" ]]; then
        die "BOOT_DIR is not empty: $BOOT_DIR"
    fi
fi
BOOT_DIR="$(cd "$BOOT_DIR" && pwd)"
SERVER_DIR="$BOOT_DIR/server"
LOG_FILE="$BOOT_DIR/server.log"
CONSOLE="$BOOT_DIR/console"
SERVER_PID=""

cleanup() {
    if [[ -n "$SERVER_PID" ]] && kill -0 "$SERVER_PID" 2>/dev/null; then
        kill -TERM "$SERVER_PID" 2>/dev/null || true
        for _ in 1 2 3 4 5 6 7 8 9 10; do
            kill -0 "$SERVER_PID" 2>/dev/null || break
            sleep 1
        done
        kill -KILL "$SERVER_PID" 2>/dev/null || true
    fi
    if [[ "$KEEP_DIR" -eq 0 ]]; then
        rm -rf "$BOOT_DIR"
    fi
}
trap cleanup EXIT
# A write to the console of a server that already died must not kill this script.
trap '' PIPE

fail() {
    if [[ -f "$LOG_FILE" ]]; then
        cat "$LOG_FILE" >&2 || true
    fi
    die "$*"
}

# Resolve and download the jar.
echo "Resolving Paper ${MC_VERSION} build ${PAPER_BUILD}..."
BUILD_JSON=$(curl -fsSL --retry 3 -H "User-Agent: ${USER_AGENT}" \
    "${API_URL}/projects/paper/versions/${MC_VERSION}/builds/${PAPER_BUILD}") ||
    die "Paper ${MC_VERSION} build ${PAPER_BUILD} was not found in the Fill API"
CHANNEL=$(jq -r '.channel // empty' <<< "$BUILD_JSON")
DOWNLOAD_URL=$(jq -r '.downloads["server:default"].url // empty' <<< "$BUILD_JSON")
FILL_SHA256=$(jq -r '.downloads["server:default"].checksums.sha256 // empty' <<< "$BUILD_JSON")
[[ -n "$DOWNLOAD_URL" && -n "$FILL_SHA256" ]] || die "Could not determine download metadata"
if [[ "$DOWNLOAD_URL" != http://* && "$DOWNLOAD_URL" != https://* ]]; then
    DOWNLOAD_URL="${API_ORIGIN}${DOWNLOAD_URL}"
fi
if [[ -n "$PAPER_SHA256" && "$FILL_SHA256" != "$PAPER_SHA256" ]]; then
    die "Fill publishes SHA-256 ${FILL_SHA256} for Paper ${MC_VERSION} build ${PAPER_BUILD}, expected ${PAPER_SHA256}"
fi
PAPER_SHA256="${PAPER_SHA256:-$FILL_SHA256}"
echo "Channel: ${CHANNEL:-unknown}"
if [[ "$CHANNEL" != "STABLE" ]]; then
    echo "Paper ${MC_VERSION} build ${PAPER_BUILD} is not a STABLE build. This only checks that the plugins load on it."
fi

mkdir -p "$SERVER_DIR/plugins"
curl -fsSL --retry 3 --retry-all-errors -H "User-Agent: ${USER_AGENT}" \
    -o "$SERVER_DIR/paper.jar" "$DOWNLOAD_URL" || die "Download failed"
ACTUAL_SHA256=$(sha256_of "$SERVER_DIR/paper.jar")
[[ "$ACTUAL_SHA256" == "$PAPER_SHA256" ]] ||
    die "paper.jar has SHA-256 ${ACTUAL_SHA256}, expected ${PAPER_SHA256}"
echo "SHA-256 verified: ${PAPER_SHA256}"

for jar in "${JARS[@]}"; do
    cp "$jar" "$SERVER_DIR/plugins/"
    echo "Plugin: $(basename "$jar")"
done
if [[ ${#DISABLED_JARS[@]} -gt 0 ]]; then
    for jar in "${DISABLED_JARS[@]}"; do
        if [[ -e "$SERVER_DIR/plugins/${jar##*/}" || -L "$SERVER_DIR/plugins/${jar##*/}" ]]; then
            die "Disabled plugin was copied: ${jar##*/}"
        fi
    done
fi

echo "eula=true" > "$SERVER_DIR/eula.txt"
cat > "$SERVER_DIR/server.properties" << EOF
server-ip=127.0.0.1
server-port=${SERVER_PORT}
online-mode=false
max-players=1
spawn-protection=0
view-distance=4
simulation-distance=4
level-type=flat
level-name=world
generate-structures=false
enable-rcon=false
enable-query=false
motd=plugin boot check
EOF

# The console is a FIFO so "stop" can be written to it, as docker/entrypoint.sh
# does. Opening it for writing waits for Java to open it for reading.
mkfifo "$CONSOLE"
echo "Starting Paper ${MC_VERSION} build ${PAPER_BUILD} on 127.0.0.1:${SERVER_PORT} (Java ${JAVA_VERSION})..."
(
    cd "$SERVER_DIR"
    exec "$JAVA_CMD" -Xms512M "-Xmx${MAX_RAM}" -jar paper.jar --nogui
) < "$CONSOLE" > "$LOG_FILE" 2>&1 &
SERVER_PID=$!
exec 3> "$CONSOLE"

elapsed=0
ready=0
while [[ "$elapsed" -lt "$STARTUP_TIMEOUT" ]]; do
    if grep -q 'Done (' "$LOG_FILE"; then
        ready=1
        break
    fi
    if ! kill -0 "$SERVER_PID" 2>/dev/null; then
        fail "Server exited before it finished starting"
    fi
    sleep 2
    elapsed=$((elapsed + 2))
done
[[ "$ready" -eq 1 ]] || fail "Server did not reach Done within ${STARTUP_TIMEOUT}s"
grep 'Done (' "$LOG_FILE"

# "Done" alone is not a pass: an old jar in the wrong place would reach it too.
if ! grep -F -q -- "Paper version ${MC_VERSION}-${PAPER_BUILD}-" "$LOG_FILE"; then
    fail "The server did not report Paper version ${MC_VERSION}-${PAPER_BUILD}"
fi

# Paper logs "Could not load plugin 'x.jar' in folder 'plugins'" for a jar it
# rejects, for example one whose api-version is newer than the server.
if grep -F -q "Could not load plugin " "$LOG_FILE"; then
    fail "A plugin jar failed to load on Paper ${MC_VERSION} build ${PAPER_BUILD}"
fi
for plugin in $EXPECTED_PLUGINS; do
    if name_was_disabled "$plugin"; then
        if grep -E -q "\[${plugin}\] ${plugin} v[^ ]+ has been enabled!" "$LOG_FILE"; then
            fail "${plugin} enabled even though DISABLED_PLUGINS excluded it"
        fi
        if grep -F -q "Enabling ${plugin} v" "$LOG_FILE"; then
            fail "${plugin} enabled even though DISABLED_PLUGINS excluded it"
        fi
        echo "Not enabled: ${plugin}"
        continue
    fi
    if grep -F -q "Error occurred while enabling ${plugin} " "$LOG_FILE"; then
        fail "${plugin} failed to enable on Paper ${MC_VERSION} build ${PAPER_BUILD}"
    fi
    if ! grep -E -q "\[${plugin}\] ${plugin} v[^ ]+ has been enabled!" "$LOG_FILE"; then
        fail "${plugin} did not enable on Paper ${MC_VERSION} build ${PAPER_BUILD}"
    fi
    echo "Enabled: ${plugin}"
done
if grep -F -q "Error occurred while enabling " "$LOG_FILE"; then
    fail "A plugin failed to enable on Paper ${MC_VERSION} build ${PAPER_BUILD}"
fi
if [[ "$BUNDLED_PLUGINS" == "1" ]]; then
    lock_file="${BUNDLED_PLUGINS_LOCK:-$ROOT_DIR/docker/bundled-plugins.lock}"
    paintball_version=$(lock_get "$lock_file" RPE_PAINTBALL_VERSION)
    rpengine_jar=""
    consider_bundled_jar() {
        local base="${1##*/}"
        case "$base" in
            RPEngine-*.jar) rpengine_jar="$1" ;;
        esac
    }
    for jar in "${JARS[@]}"; do
        consider_bundled_jar "$jar"
    done
    if [[ ${#DISABLED_JARS[@]} -gt 0 ]]; then
        for jar in "${DISABLED_JARS[@]}"; do
            consider_bundled_jar "$jar"
        done
    fi
    [[ -n "$rpengine_jar" ]] || fail "RPEngine jar was not built"
    rpengine_version=$(plugin_yml_field "$rpengine_jar" version)
    [[ "$rpengine_version" =~ ^[0-9]+(\.[0-9]+)*$ ]] || fail "RPEngine plugin.yml version is ${rpengine_version}"
    require_bundled() {
        local name="$1"
        local version="$2"
        if grep -F -q "Disabling ${name} v${version}" "$LOG_FILE"; then
            fail "${name} v${version} disabled itself during startup"
        fi
        if ! grep -F -q "Enabling ${name} v${version}" "$LOG_FILE"; then
            fail "${name} v${version} did not enable on Paper ${MC_VERSION} build ${PAPER_BUILD}"
        fi
        echo "Enabled: ${name} v${version}"
    }
    bundled_present=1
    if name_was_disabled RPEngine; then
        if grep -F -q "Enabling RPEngine v${rpengine_version}" "$LOG_FILE"; then
            fail "RPEngine enabled even though DISABLED_PLUGINS excluded it"
        fi
        echo "Not enabled: RPEngine"
        bundled_present=0
    else
        require_bundled RPEngine "$rpengine_version"
    fi
    if name_was_disabled RPEPaintball; then
        if grep -F -q "Enabling RPEPaintball v${paintball_version}" "$LOG_FILE"; then
            fail "RPEPaintball enabled even though DISABLED_PLUGINS excluded it"
        fi
        echo "Not enabled: RPEPaintball"
        bundled_present=0
    else
        require_bundled RPEPaintball "$paintball_version"
    fi
    if [[ "$bundled_present" -eq 1 ]]; then
        if ! grep -F -q "Paintball adapter is listening for PaintballHitEvent" "$LOG_FILE"; then
            fail "ArenaAnnouncer did not hook RPEPaintball events"
        fi
        if grep -F -q "Paintball adapter is dormant" "$LOG_FILE"; then
            fail "ArenaAnnouncer left the paintball adapter dormant"
        fi
        if ! grep -F -q "RPEPaintball v${paintball_version} is installed." "$LOG_FILE"; then
            fail "PaintballAutoJoin did not detect RPEPaintball"
        fi
        if ! grep -F -q "RPEngine v${rpengine_version} is installed." "$LOG_FILE"; then
            fail "PaintballAutoJoin did not detect RPEngine"
        fi
        echo "ArenaAnnouncer hooked RPEPaintball; PaintballAutoJoin saw RPEngine and RPEPaintball"
    else
        echo "Skipping paintball hook checks because DISABLED_PLUGINS excluded RPEngine or RPE Paintball"
    fi
fi
if ls "$SERVER_DIR"/crash-reports/*.txt >/dev/null 2>&1; then
    fail "The server wrote a crash report"
fi

# Stop from the console, which saves the world. The first "stop" can race the
# console opening on the "Done (" line, so send it again if nothing happened.
echo "Stopping the server..."
echo stop >&3 || true
elapsed=0
while kill -0 "$SERVER_PID" 2>/dev/null; do
    if [[ "$elapsed" -ge "$STOP_TIMEOUT" ]]; then
        fail "Server did not exit within ${STOP_TIMEOUT}s of stop"
    fi
    sleep 1
    elapsed=$((elapsed + 1))
    if [[ $((elapsed % 10)) -eq 0 ]] && ! grep -E -q "$SHUTDOWN_LINES" "$LOG_FILE"; then
        echo stop >&3 || true
    fi
done
status=0
wait "$SERVER_PID" || status=$?
SERVER_PID=""
exec 3>&-
[[ "$status" -eq 0 ]] || fail "Server exited with status ${status} after stop"
[[ -f "$SERVER_DIR/world/level.dat" ]] || fail "The world was not saved"

echo "Paper ${MC_VERSION} build ${PAPER_BUILD} (${CHANNEL:-unknown}): ${EXPECTED_PLUGINS} enabled, clean stop"
