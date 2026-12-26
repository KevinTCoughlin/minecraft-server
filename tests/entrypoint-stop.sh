#!/usr/bin/env bash
# Run docker/entrypoint.sh against a fake JVM.
# Minecraft 26.4 drops console commands until "Done (". These cases check
# that SIGTERM before that line still shuts the process down, that SIGTERM
# after it sends one "stop", and that a "stop" ignored on the ready edge is
# sent once more and not a third time.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ENTRYPOINT="${ROOT_DIR}/docker/entrypoint.sh"

fail() {
    echo "FAIL: $*" >&2
    exit 1
}

EP_PID=""
TIMER_PID=""
WORK=""

cleanup() {
    if [[ -n "$TIMER_PID" ]]; then
        kill "$TIMER_PID" 2>/dev/null || true
        wait "$TIMER_PID" 2>/dev/null || true
        TIMER_PID=""
    fi
    if [[ -n "$EP_PID" ]]; then
        # The entrypoint is its own process group (monitor mode below).
        kill -KILL -- -"$EP_PID" 2>/dev/null || kill -KILL "$EP_PID" 2>/dev/null || true
        wait "$EP_PID" 2>/dev/null || true
        EP_PID=""
    fi
    if [[ -n "$WORK" && -d "$WORK" ]]; then
        rm -rf "$WORK"
        WORK=""
    fi
    rm -rf \
        /tmp/minecraft-console \
        /tmp/minecraft-server-ready \
        /tmp/minecraft-stop-requested \
        /tmp/minecraft-stop-once \
        /tmp/minecraft-stop-once.retry
}
trap cleanup EXIT

# Each background entrypoint gets its own process group so a timeout can
# reap Java, the FIFO holder, and the readiness watcher together.
set -m

write_fake_java() {
    local dest="$1"
    cat >"$dest" <<'EOF'
#!/usr/bin/env bash
# Fake Paper. Ignores JVM args. Reads console commands from stdin.
set -euo pipefail
# The ready writer exits while this shell is blocked in read. Ignore
# SIGCHLD so that exit cannot interrupt the read and hand the same line back.
trap '' CHLD
mkdir -p logs
touch logs/java-started
mode="${MC_FAKE_JAVA_MODE:-accept}"
delay="${MC_FAKE_JAVA_READY_DELAY:-1}"
shutdown_delay="${MC_FAKE_JAVA_SHUTDOWN_DELAY:-0}"
log="logs/latest.log"
stops="logs/stops"

(
    sleep "$delay"
    printf '%s\n' '[00:00:01] [Server thread/INFO]: Done (1.000s)! For help, type "help"' >>"$log"
) &
ready_writer=$!

post_ready_stops=0
while IFS= read -r line; do
    [[ "$line" == "stop" ]] || continue
    if [[ ! -f "$log" ]] || ! grep -q -F 'Done (' "$log"; then
        printf 'early\n' >>"$stops"
        continue
    fi
    post_ready_stops=$((post_ready_stops + 1))
    if [[ "$mode" == "drop-first" && "$post_ready_stops" -eq 1 ]]; then
        printf 'dropped-after-ready\n' >>"$stops"
        continue
    fi
    if [[ -f logs/accepted-stop ]]; then
        printf 'duplicate-stop\n' >>"$log"
        wait "$ready_writer" 2>/dev/null || true
        exit 3
    fi
    touch logs/accepted-stop
    if [[ "$shutdown_delay" != "0" ]]; then
        sleep "$shutdown_delay"
    fi
    printf '%s\n' '[00:00:02] [Server thread/INFO]: Stopping the server' >>"$log"
    printf '%s\n' '[00:00:02] [Server thread/INFO]: Saving worlds' >>"$log"
    wait "$ready_writer" 2>/dev/null || true
    ready_writer=""
    # Stay up long enough for a second "stop" to arrive if one is sent.
    while IFS= read -r -t 4 extra; do
        if [[ "$extra" == "stop" ]]; then
            printf 'duplicate-stop\n' >>"$log"
            wait "$ready_writer" 2>/dev/null || true
            exit 3
        fi
    done
    wait "$ready_writer" 2>/dev/null || true
    exit 0
done
wait "$ready_writer" 2>/dev/null || true
exit 1
EOF
    chmod 755 "$dest"
    bash -n "$dest"
}

dump_case() {
    local work="$1"
    local data="$2"
    echo "--- entrypoint stdout ---" >&2
    cat "$work/stdout" >&2 || true
    echo "--- entrypoint stderr ---" >&2
    cat "$work/stderr" >&2 || true
    echo "--- server log ---" >&2
    cat "$data/logs/latest.log" >&2 || true
    echo "--- stop trace ---" >&2
    cat "$data/logs/stops" >&2 || true
    # Which path wrote each "stop", and the clock samples behind a retry.
    echo "--- stop files ---" >&2
    ls -ld --time-style=full-iso /tmp/minecraft-* >&2 || true
    cat /tmp/minecraft-stop-once/at /proc/uptime >&2 || true
    echo "--- entrypoint trace (stop path) ---" >&2
    grep -E 'request_stop|send_stop_once|MONO_MS=|sent_at=|delta=|mkdir|printf|shutdown_logged' \
        "$work/trace" 2>/dev/null | tail -n 120 >&2 || true
}

run_case() {
    local name="$1"
    local mode="$2"
    local when="$3"
    local home data

    WORK="$(mktemp -d)"
    home="${WORK}/opt"
    data="${WORK}/data"
    mkdir -p "$home/bin" "$data"

    cat >"$home/jvm-opts.sh" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' '-Dmc.test=1'
EOF
    chmod 755 "$home/jvm-opts.sh"
    write_fake_java "$home/bin/java"
    if [[ -n "${MC_FAKE_DATE_JUMP_MS:-}" ]]; then
        # A date(1) that steps forward. The stop retry must ignore it.
        local real_date
        real_date="$(PATH="/usr/bin:/bin" command -v date)"
        cat >"$home/bin/date" <<EOF
#!/usr/bin/env bash
set -euo pipefail
real_date=${real_date}
jump_ms=${MC_FAKE_DATE_JUMP_MS}
marker="\${MC_FAKE_DATE_MARKER:?}"
fmt="\${1:-}"
real="\$("\$real_date" +%s%3N)"
if [[ ! -f "\$marker" ]]; then
    printf '%s\n' "\$real" >"\$marker"
fi
base="\$(<"\$marker")"
count_file="\${marker}.count"
count=0
if [[ -f "\$count_file" ]]; then
    count="\$(<"\$count_file")"
fi
count=\$((count + 1))
printf '%s\n' "\$count" >"\$count_file"
ms="\$base"
if [[ "\$count" -gt 1 ]]; then
    ms=\$((base + jump_ms))
fi
case "\$fmt" in
    +%s%3N) printf '%s\n' "\$ms" ;;
    +%s) printf '%s\n' "\$((ms / 1000))" ;;
    *) exec "\$real_date" "\$@" ;;
esac
EOF
        chmod 755 "$home/bin/date"
        bash -n "$home/bin/date"
    fi

    PATH="${home}/bin:${PATH}" \
        MC_ENTRY_HOME="$home" \
        MC_ENTRY_DATA_DIR="$data" \
        MC_FAKE_JAVA_MODE="$mode" \
        MC_FAKE_JAVA_READY_DELAY="${MC_FAKE_JAVA_READY_DELAY:-1}" \
        MC_FAKE_JAVA_SHUTDOWN_DELAY="${MC_FAKE_JAVA_SHUTDOWN_DELAY:-0}" \
        MC_STOP_POLL_SECONDS="${MC_STOP_POLL_SECONDS:-0.2}" \
        MC_IDLE_POLL_SECONDS="${MC_IDLE_POLL_SECONDS:-1}" \
        MC_FAKE_DATE_MARKER="${WORK}/date-base" \
        BASH_XTRACEFD=9 PS4='+ ${EPOCHREALTIME} ${BASHPID} ' \
        bash -x "$ENTRYPOINT" >"$WORK/stdout" 2>"$WORK/stderr" 9>"$WORK/trace" &
    EP_PID=$!
    (
        sleep 20
        kill -KILL -- -"$EP_PID" 2>/dev/null || true
    ) &
    TIMER_PID=$!

    if [[ "$when" == "early" || "$when" == "early-twice" ]]; then
        local _i
        for _i in $(seq 1 50); do
            [[ -f "$data/logs/java-started" ]] && break
            sleep 0.1
        done
        if [[ ! -f "$data/logs/java-started" ]]; then
            dump_case "$WORK" "$data"
            fail "${name}: java did not start"
        fi
        if [[ -f "$data/logs/latest.log" ]] && grep -q -F 'Done (' "$data/logs/latest.log"; then
            dump_case "$WORK" "$data"
            fail "${name}: server was already ready before SIGTERM"
        fi
        kill -TERM "$EP_PID"
        if [[ "$when" == "early-twice" ]]; then
            sleep 0.2
            kill -TERM "$EP_PID"
        fi
    else
        local _i
        for _i in $(seq 1 80); do
            if [[ -f "$data/logs/latest.log" ]] && grep -q -F 'Done (' "$data/logs/latest.log"; then
                break
            fi
            sleep 0.1
        done
        if [[ ! -f "$data/logs/latest.log" ]] || ! grep -q -F 'Done (' "$data/logs/latest.log"; then
            dump_case "$WORK" "$data"
            fail "${name}: server did not reach Done"
        fi
        kill -TERM "$EP_PID"
        if [[ "$when" == "ready-twice" ]]; then
            sleep 0.2
            kill -TERM "$EP_PID"
        fi
    fi

    local status
    set +e
    wait "$EP_PID"
    status=$?
    set -e
    EP_PID=""
    kill "$TIMER_PID" 2>/dev/null || true
    wait "$TIMER_PID" 2>/dev/null || true
    TIMER_PID=""

    if [[ "$status" -ne 0 ]]; then
        dump_case "$WORK" "$data"
        fail "${name}: entrypoint exited ${status}"
    fi
    if grep -q 'Broken pipe' "$WORK/stderr"; then
        dump_case "$WORK" "$data"
        fail "${name}: status write hit EPIPE"
    fi
    if [[ -f "$data/logs/stops" ]] && grep -q '^early$' "$data/logs/stops"; then
        dump_case "$WORK" "$data"
        fail "${name}: stop was written before Done"
    fi
    if [[ -f "$data/logs/latest.log" ]] && grep -q 'duplicate-stop' "$data/logs/latest.log"; then
        dump_case "$WORK" "$data"
        fail "${name}: stop was sent twice to a server that was already stopping"
    fi
    local done_line stop_line stop_count
    done_line=$(grep -n -F -m 1 'Done (' "$data/logs/latest.log" | cut -d: -f1)
    stop_line=$(grep -n -F -m 1 'Stopping the server' "$data/logs/latest.log" | cut -d: -f1)
    [[ -n "$done_line" && -n "$stop_line" && "$done_line" -lt "$stop_line" ]] || {
        dump_case "$WORK" "$data"
        fail "${name}: expected Done before Stopping the server"
    }
    stop_count=$(grep -c -F 'Stopping the server' "$data/logs/latest.log" || true)
    [[ "$stop_count" == "1" ]] || {
        dump_case "$WORK" "$data"
        fail "${name}: expected one shutdown, found ${stop_count}"
    }
    if [[ "$mode" == "drop-first" ]]; then
        if [[ ! -f "$data/logs/stops" ]] || ! grep -q 'dropped-after-ready' "$data/logs/stops"; then
            dump_case "$WORK" "$data"
            fail "${name}: expected the first post-ready stop to be ignored once"
        fi
    fi

    rm -rf "$WORK"
    WORK=""
    echo "ok ${name}"
}

case_filter="${1:-all}"
want_case() {
    [[ "$case_filter" == "all" || "$case_filter" == "$1" ]]
}

if want_case "early-stop"; then
    run_case "early-stop" accept early
fi
if want_case "stop-after-ready"; then
    run_case "stop-after-ready" accept ready
fi
if want_case "repeated-sigterm-early"; then
    run_case "repeated-sigterm-early" accept early-twice
fi
if want_case "repeated-sigterm-ready"; then
    MC_FAKE_JAVA_SHUTDOWN_DELAY=0.8 run_case "repeated-sigterm-ready" accept ready-twice
fi
if want_case "retry-ignored-stop"; then
    run_case "retry-ignored-stop" drop-first early
fi
# A wall clock that jumps 5s on the second read used to satisfy the retry
# delay immediately and write a second "stop" while shutdown was still being
# logged. The server then exited 3. Poll quickly and hold the shutdown line
# so the watcher is awake inside that window.
if want_case "clock-jump-one-stop"; then
    MC_FAKE_JAVA_SHUTDOWN_DELAY=0.6 \
        MC_STOP_POLL_SECONDS=0.05 \
        MC_IDLE_POLL_SECONDS=0.05 \
        MC_FAKE_DATE_JUMP_MS=5000 \
        run_case "clock-jump-one-stop" accept ready
fi
echo "Entrypoint stop tests passed"
