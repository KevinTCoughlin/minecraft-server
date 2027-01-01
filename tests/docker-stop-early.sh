#!/usr/bin/env bash
# Start the Paper image and send SIGTERM while it is still booting.
# Minecraft 26.4 drops console commands until "Done (", so an entrypoint
# that writes "stop" immediately leaves the JVM up until Docker's grace
# period expires and the container is SIGKILLed (exit 137).
# This passes when the container reaches Done, saves, and exits 0.
set -euo pipefail

IMAGE="${1:-minecraft-server:smoke}"
NAME="${SMOKE_EARLY_NAME:-mc-smoke-early}"
DATA_DIR="${SMOKE_DATA_DIR:-$(mktemp -d "${TMPDIR:-/tmp}/mc-smoke-early.XXXXXX")}"
LOG_FILE="${DATA_DIR}/smoke.log"
# Startup on a fresh volume can take a few minutes. The grace period has to
# cover that boot plus the save, because "stop" is sent before Done.
STOP_GRACE="${STOP_GRACE:-360}"
# Signal as soon as Paper prints its first line, or at 5s, whichever is
# first. docker logs can lag; a signal after 8s did not stay in the window.
SIGNAL_AFTER="${SIGNAL_AFTER:-5}"
SIGNAL_LIMIT="${SIGNAL_LIMIT:-8}"

cleanup() {
    docker rm -f "$NAME" >/dev/null 2>&1 || true
}
trap cleanup EXIT

if ! command -v docker >/dev/null 2>&1; then
    echo "docker is required for the early-stop smoke test" >&2
    exit 1
fi

fail() {
    echo "$*" >&2
    if [[ -f "$LOG_FILE" ]]; then
        cat "$LOG_FILE" >&2 || true
    fi
    exit 1
}

mkdir -p "$DATA_DIR"
chmod 777 "$DATA_DIR"

cat >"$DATA_DIR/server.properties" <<'EOF'
server-port=25565
online-mode=false
max-players=1
spawn-protection=0
view-distance=4
simulation-distance=4
level-type=flat
level-name=world
generate-structures=false
spawn-monsters=false
spawn-animals=false
enable-command-block=false
enable-rcon=false
motd=smoke
sync-chunk-writes=true
EOF

docker rm -f "$NAME" >/dev/null 2>&1 || true
docker run -d \
    --name "$NAME" \
    --read-only \
    --cap-drop ALL \
    --security-opt no-new-privileges:true \
    --memory 4g \
    --cpus 2 \
    --stop-timeout "$STOP_GRACE" \
    --tmpfs /tmp:rw,nosuid,size=256m \
    -v "$DATA_DIR:/data" \
    -e MAX_RAM_PERCENTAGE=50 \
    -e INITIAL_RAM_PERCENTAGE=50 \
    "$IMAGE"

started=$(docker inspect -f '{{.State.StartedAt}}' "$NAME")
start_epoch=$(date -d "$started" +%s)

signaled_at=""
while true; do
    if ! grep -qx true < <(docker inspect -f '{{.State.Running}}' "$NAME" 2>/dev/null); then
        docker logs "$NAME" >"$LOG_FILE" 2>&1 || true
        fail "Container exited before SIGTERM"
    fi
    docker logs "$NAME" >"$LOG_FILE" 2>&1 || true
    now=$(date +%s)
    elapsed=$((now - start_epoch))
    if grep -q -F 'Done (' "$LOG_FILE"; then
        fail "Server reached Done ${elapsed}s after start, before SIGTERM"
    fi
    java_up=0
    if grep -q -F 'Starting minecraft server' "$LOG_FILE"; then
        java_up=1
    fi
    if [[ "$java_up" -eq 1 || "$elapsed" -ge "$SIGNAL_AFTER" ]]; then
        signaled_at=$elapsed
        break
    fi
    if [[ "$elapsed" -ge "$SIGNAL_LIMIT" ]]; then
        fail "Paper did not print a startup line within ${SIGNAL_LIMIT}s"
    fi
    sleep 0.4
done

if [[ "$signaled_at" -gt "$SIGNAL_LIMIT" ]]; then
    fail "SIGTERM at ${signaled_at}s is past the ${SIGNAL_LIMIT}s window"
fi
echo "Sending SIGTERM ${signaled_at}s after container start (before Done)"

if ! docker stop -t "$STOP_GRACE" "$NAME"; then
    docker logs "$NAME" >"$LOG_FILE" 2>&1 || true
    fail "docker stop failed"
fi

exit_code=$(docker inspect -f '{{.State.ExitCode}}' "$NAME")
docker logs "$NAME" >"$LOG_FILE" 2>&1 || true
if [[ "$exit_code" == "137" ]]; then
    fail "Container was SIGKILLed (exit 137). Early stop was dropped and the grace period expired."
fi
if [[ "$exit_code" != "0" ]]; then
    fail "Container exit code was ${exit_code}, expected 0"
fi

done_line=$(grep -n -F -m 1 'Done (' "$LOG_FILE" | cut -d: -f1 || true)
stop_line=$(grep -n -E -m 1 'Stopping server|Saving players|Saving worlds|All dimensions are saved' "$LOG_FILE" | cut -d: -f1 || true)
if [[ -z "$done_line" || -z "$stop_line" || "$done_line" -ge "$stop_line" ]]; then
    fail "Expected Done ( before shutdown. done=${done_line:-missing} shutdown=${stop_line:-missing}"
fi
if ! grep -E -q 'Saving worlds|Saving players|All dimensions are saved|ThreadedAnvilChunkStorage' "$LOG_FILE"; then
    fail "Graceful stop did not save the world"
fi
if [[ ! -f "$DATA_DIR/world/level.dat" ]]; then
    fail "World was not written to the mounted data volume"
fi

echo "Early docker stop test passed (${signaled_at}s, exit ${exit_code})"
if [[ -z "${SMOKE_DATA_DIR:-}" ]]; then
    if ! rm -rf "$DATA_DIR" 2>/dev/null; then
        sudo rm -rf "$DATA_DIR"
    fi
fi
