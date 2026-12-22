#!/usr/bin/env bash
# Start Paper as the container's main process and turn SIGTERM into the
# console "stop" command so the world is saved. Docker's stop grace period is
# the outer bound; this process must be the one that receives SIGTERM (tini
# forwards it here, and Java is a child so it is not killed immediately).
#
# Minecraft 26.4 rejects console commands until the server logs "Done (".
# A SIGTERM before that line is remembered and "stop" is written once the
# line is in the log. A SIGTERM after "Done (" still writes "stop" immediately.
# A second "stop" is written only when the first one did not start shutdown.

set -euo pipefail

# A closed console FIFO returns EPIPE. Ignore the signal so a late "stop"
# write cannot abort this script before Java has been reaped.
trap '' PIPE

if [[ $# -gt 0 ]]; then
    echo "This image starts Paper from its entrypoint. Pass settings with environment variables, not command arguments." >&2
    exit 1
fi

# Image installs the helper next to this script. The repo keeps it in scripts/.
_entry_dir="${BASH_SOURCE[0]%/*}"
if [[ -f "${_entry_dir}/disabled-plugins.sh" ]]; then
    # shellcheck disable=SC1091
    source "${_entry_dir}/disabled-plugins.sh"
elif [[ -f "${_entry_dir}/../scripts/disabled-plugins.sh" ]]; then
    # shellcheck disable=SC1091
    source "${_entry_dir}/../scripts/disabled-plugins.sh"
else
    echo "disabled-plugins.sh was not found next to the entrypoint" >&2
    exit 1
fi
unset _entry_dir

# Image paths. MC_ENTRY_DATA_DIR and MC_ENTRY_HOME are for the fake-JVM test;
# the container does not set them.
DATA_DIR="${MC_ENTRY_DATA_DIR:-/data}"
MC_HOME="${MC_ENTRY_HOME:-/opt/minecraft}"
DEFAULTS_DIR="$MC_HOME/defaults"
PLUGINS_DIR="$MC_HOME/plugins"
FIFO=/tmp/minecraft-console
# /tmp is the writable tmpfs. The trap and the readiness watcher share these
# because a background watcher cannot see later assignments in this shell.
READY_FLAG=/tmp/minecraft-server-ready
STOP_FLAG=/tmp/minecraft-stop-requested
STOP_LOCK=/tmp/minecraft-stop-once
# Seconds to wait after "stop" before deciding the server ignored it.
# MC_STOP_RETRY_SECONDS is for tests. The wait is monotonic milliseconds from
# /proc/uptime. Wall-clock time is not used: a step of a few seconds used to
# look like the wait had already elapsed and a second "stop" was written
# while the server was already shutting down.
STOP_RETRY_SECONDS="${MC_STOP_RETRY_SECONDS:-2}"
if [[ ! "$STOP_RETRY_SECONDS" =~ ^[0-9]+$ ]]; then
    echo "MC_STOP_RETRY_SECONDS must be a non-negative integer" >&2
    exit 1
fi
# MC_STOP_POLL_SECONDS / MC_IDLE_POLL_SECONDS are for tests. Idle is the
# poll once the server is ready and nobody has asked it to stop.
STOP_POLL_SECONDS="${MC_STOP_POLL_SECONDS:-0.2}"
IDLE_POLL_SECONDS="${MC_IDLE_POLL_SECONDS:-1}"
if [[ ! "$STOP_POLL_SECONDS" =~ ^[0-9]+([.][0-9]+)?$ ]]; then
    echo "MC_STOP_POLL_SECONDS must be a non-negative number" >&2
    exit 1
fi
if [[ ! "$IDLE_POLL_SECONDS" =~ ^[0-9]+([.][0-9]+)?$ ]]; then
    echo "MC_IDLE_POLL_SECONDS must be a non-negative number" >&2
    exit 1
fi

if [[ ! -w /tmp ]]; then
    echo "/tmp is not writable. With a read-only root filesystem, mount a tmpfs on /tmp." >&2
    exit 1
fi

mkdir -p \
    "$DATA_DIR/plugins" \
    "$DATA_DIR/logs" \
    "$DATA_DIR/config" \
    "${HEAP_DUMP_PATH:-$DATA_DIR/dumps}"

copy_if_missing() {
    local source="$1"
    local target="$2"
    if [[ ! -e "$target" ]]; then
        cp -a "$source" "$target"
    fi
}

# Remove a regular file, or unlink a symlink without following it.
unlink_file_or_symlink() {
    local path="$1"
    if [[ -L "$path" ]]; then
        rm -- "$path"
        return 0
    fi
    if [[ -f "$path" ]]; then
        rm -f -- "$path"
        return 0
    fi
    return 1
}

# Move a previously copied bundled jar to plugins/.disabled/. A symlink is
# unlinked and its target is left alone. A /dev/null symlink becomes nothing.
move_bundled_jar_aside() {
    local path="$1"
    local disabled_dir="$2"
    local base aside

    base="${path##*/}"
    if [[ -L "$path" ]]; then
        rm -- "$path"
        echo "Removed symlink ${base} from plugins/ (disabled bundled plugin); did not follow it"
        return 0
    fi
    if [[ ! -e "$path" ]]; then
        return 0
    fi
    if [[ ! -f "$path" ]]; then
        echo "Refusing to move ${path}: not a file" >&2
        exit 1
    fi
    if [[ -L "$disabled_dir" ]]; then
        echo "Refusing to move ${base} into ${disabled_dir}: that path is a symlink" >&2
        exit 1
    fi
    mkdir -p "$disabled_dir"
    aside="${disabled_dir}/${base}"
    if [[ -L "$aside" || -f "$aside" ]]; then
        unlink_file_or_symlink "$aside" || true
    elif [[ -e "$aside" ]]; then
        echo "Refusing to move ${base} onto ${aside}: not a file" >&2
        exit 1
    fi
    mv -- "$path" "$aside"
    echo "Moved bundled plugin ${base} aside to plugins/.disabled/${base}"
}

# True when NEEDLE is one of the remaining arguments.
jar_is_listed() {
    local needle="$1"
    shift
    local item
    for item in "$@"; do
        [[ "$item" == "$needle" ]] && return 0
    done
    return 1
}

# True when GLOB belongs to one of the disabled baked jars: the jar basename
# matches the glob, or the glob is another filename of that same plugin
# (RPEngine.jar, RPEngine-*.jar, rp-engine-*.jar, RPEPaintball.jar, and
# RPE-paintball-*.jar).
glob_matches_disabled_jar() {
    local glob="$1"
    shift
    local jar base stem glob_body glob_key stem_key
    glob_body=$(disabled_plugins_lower "$glob")
    glob_body="${glob_body//\*/}"
    glob_body="${glob_body%.jar}"
    glob_key=$(disabled_plugins_alnum "$glob_body")
    for jar in "$@"; do
        base="${jar##*/}"
        # The glob comes from .bundled-replace (RPEngine-*.jar and similar).
        # shellcheck disable=SC2254
        case "$base" in
            $glob) return 0 ;;
        esac
        [[ ${#glob_key} -ge 3 ]] || continue
        stem=$(disabled_plugins_stem "$(disabled_plugins_base "$base")")
        stem_key=$(disabled_plugins_alnum "$stem")
        if [[ "$glob_key" == "$stem_key" ]]; then
            return 0
        fi
        stem_key=$(disabled_plugins_alnum "${stem%-plugin}")
        if [[ "$glob_key" == "$stem_key" ]]; then
            return 0
        fi
    done
    return 1
}

# Copy one baked jar. A symlink at the destination is removed first so the
# write cannot follow it (a plugins/*.jar -> /dev/null link used to swallow
# the copy). The link's target is not changed.
install_bundled_jar() {
    local jar="$1"
    local data_plugins="$2"
    local base dest

    base="${jar##*/}"
    dest="${data_plugins}/${base}"
    if [[ -L "$dest" ]]; then
        rm -- "$dest"
        echo "Replaced symlink plugins/${base} with the bundled jar; did not follow it"
    elif [[ -e "$dest" && ! -f "$dest" ]]; then
        echo "Refusing to copy bundled plugin ${base} onto ${dest}: not a file" >&2
        exit 1
    fi
    cp -f -- "$jar" "$dest"
}

# Copy baked jars into the data volume's plugins directory.
# DISABLED_PLUGINS skips named jars and moves a previously copied copy of
# that same bundled jar to plugins/.disabled/. Jars the image does not
# bundle are left where they are. BUNDLED_PLUGINS is not read: that variable
# only changes which jars tests/paper-plugin-boot.sh downloads.
# .bundled-replace lists jar globs (one per line). Other files that match a
# glob are removed so a hand-placed older jar is not loaded beside the baked
# one. When the baked jar those globs belong to is disabled, the matches are
# moved aside instead. Only files directly in plugins/ are removed or copied.
# Config and arena directories under plugins/ are left as they are.
sync_plugin_jars() {
    local plugins_dir="$1"
    local data_plugins="$2"
    [[ -d "$plugins_dir" ]] || return 0
    mkdir -p "$data_plugins"

    local nullglob_was=0
    if shopt -q nullglob; then
        nullglob_was=1
    fi
    shopt -s nullglob

    local jars=()
    local disabled=()
    local jar
    for jar in "$plugins_dir"/*.jar; do
        jars+=("$jar")
        if plugin_jar_disabled "$jar"; then
            disabled+=("$jar")
        fi
    done

    local manifest="${plugins_dir}/.bundled-replace"
    if [[ -f "$manifest" ]]; then
        local glob old base
        while IFS= read -r glob || [[ -n "$glob" ]]; do
            [[ -z "$glob" || "$glob" == \#* ]] && continue
            if [[ ! "$glob" =~ ^[A-Za-z0-9._*-]+\.jar$ ]]; then
                echo "Refusing plugin replace pattern: ${glob}" >&2
                exit 1
            fi
            if [[ ${#disabled[@]} -gt 0 ]] && glob_matches_disabled_jar "$glob" "${disabled[@]}"; then
                for old in "$data_plugins"/$glob; do
                    [[ -e "$old" || -L "$old" ]] || continue
                    move_bundled_jar_aside "$old" "$data_plugins/.disabled"
                done
                continue
            fi
            for old in "$data_plugins"/$glob; do
                [[ -e "$old" || -L "$old" ]] || continue
                base=${old##*/}
                if [[ -f "${plugins_dir}/${base}" ]]; then
                    continue
                fi
                if [[ -L "$old" ]]; then
                    rm -- "$old"
                    echo "Removed symlink ${base} from plugins/ (bundled plugin replace); did not follow it"
                    continue
                fi
                if [[ -f "$old" ]]; then
                    rm -f -- "$old"
                fi
            done
        done < "$manifest"
    fi

    local dest listed
    if [[ ${#jars[@]} -gt 0 ]]; then
        for jar in "${jars[@]}"; do
            listed=0
            if [[ ${#disabled[@]} -gt 0 ]] && jar_is_listed "$jar" "${disabled[@]}"; then
                listed=1
            fi
            if [[ "$listed" -eq 1 ]]; then
                echo "Skipping bundled plugin ${jar##*/} (DISABLED_PLUGINS)"
                dest="${data_plugins}/${jar##*/}"
                if [[ -e "$dest" || -L "$dest" ]]; then
                    move_bundled_jar_aside "$dest" "$data_plugins/.disabled"
                fi
                continue
            fi
            install_bundled_jar "$jar" "$data_plugins"
        done
        disabled_plugins_warn_unknown "${jars[@]}"
    else
        disabled_plugins_warn_unknown
    fi

    if [[ "$nullglob_was" -eq 0 ]]; then
        shopt -u nullglob
    fi
}

if [[ -d "$DEFAULTS_DIR" ]]; then
    copy_if_missing "$DEFAULTS_DIR/server.properties" "$DATA_DIR/server.properties"
    copy_if_missing "$DEFAULTS_DIR/bukkit.yml" "$DATA_DIR/bukkit.yml"
    copy_if_missing "$DEFAULTS_DIR/spigot.yml" "$DATA_DIR/spigot.yml"
    if [[ -d "$DEFAULTS_DIR/config" ]]; then
        while IFS= read -r -d '' config; do
            copy_if_missing "$config" "$DATA_DIR/config/$(basename "$config")"
        done < <(find "$DEFAULTS_DIR/config" -maxdepth 1 -type f -print0)
    fi
fi

if [[ ! -f "$DATA_DIR/eula.txt" ]] || ! grep -q 'eula=true' "$DATA_DIR/eula.txt"; then
    printf 'eula=true\n' > "$DATA_DIR/eula.txt"
fi

sync_plugin_jars "$PLUGINS_DIR" "$DATA_DIR/plugins"

if [[ -n "${RCON_PASSWORD:-}" ]]; then
    if [[ ! "$RCON_PASSWORD" =~ ^[A-Za-z0-9_-]+$ ]]; then
        echo "RCON_PASSWORD may only contain letters, digits, _ and -" >&2
        exit 1
    fi
    sed -i \
        -e 's/^enable-rcon=.*/enable-rcon=true/' \
        -e "s/^rcon.password=.*/rcon.password=${RCON_PASSWORD}/" \
        "$DATA_DIR/server.properties"
fi

export MEMORY_MODE="${MEMORY_MODE:-container}"
export HEAP_DUMP_PATH="${HEAP_DUMP_PATH:-$DATA_DIR/dumps}"
export GC_TYPE="${GC_TYPE:-g1gc}"

# jvm-opts.sh sizes the heap. A container limit keeps the percentage heap.
# With no limit it picks a safe default, prints a banner on stderr, and still
# starts. Bad MEMORY values fail here instead of launching Java.
flags_file=$(mktemp)
if ! "$MC_HOME/jvm-opts.sh" >"$flags_file"; then
    rm -f "$flags_file"
    exit 1
fi
flags=()
while IFS= read -r flag; do
    if [[ -n "$flag" ]]; then
        flags+=("$flag")
    fi
done <"$flags_file"
rm -f "$flags_file"
if [[ ${#flags[@]} -eq 0 ]]; then
    echo "No JVM flags produced" >&2
    exit 1
fi

if [[ -n "${JVM_OPTS:-}" ]]; then
    # JVM_OPTS is an optional space-separated list of extra flags from the operator.
    # shellcheck disable=SC2206
    extra=($JVM_OPTS)
    flags+=("${extra[@]}")
fi

cd "$DATA_DIR"
echo "JVM flags: ${flags[*]}"

rm -f "$FIFO"
mkfifo "$FIFO"

# Hold the write end open so Java does not see EOF on stdin. The open blocks
# until the read end below is opened, so this must stay in the background.
tail -f /dev/null > "$FIFO" &
HOLDER_PID=$!

JAVA_PID=""
STOP_REQUESTED=0
WATCHER_PID=""

# A restarted entrypoint in the same mount must not inherit a previous stop.
rm -rf "$READY_FLAG" "$STOP_FLAG" "$STOP_LOCK" "${STOP_LOCK}.retry"

cleanup_holder() {
    if [[ -n "${HOLDER_PID}" ]]; then
        kill "$HOLDER_PID" 2>/dev/null || true
        wait "$HOLDER_PID" 2>/dev/null || true
        HOLDER_PID=""
    fi
}

# Paper writes this line to logs/latest.log and to stdout:
#   Done (3.142s)! For help, type "help"
# The log is the copy this process can read without taking Java's stdout.
# Console commands are accepted once that line exists.
server_is_ready() {
    if [[ -f "$READY_FLAG" ]]; then
        return 0
    fi
    local log_file="$DATA_DIR/logs/latest.log"
    if [[ -f "$log_file" ]] && grep -q -F 'Done (' "$log_file" 2>/dev/null; then
        touch "$READY_FLAG"
        return 0
    fi
    return 1
}

# Milliseconds since boot. Printed nowhere: a command substitution is a pipe,
# and a closed read end makes bash's printf report "write error: Broken pipe".
# With SIGPIPE ignored that is exit status 1; if the signal is delivered,
# bash can leave the script before "|| true" runs. Callers must not turn a
# failed read into the container's exit code. MONO_MS is empty on failure.
mono_ms() {
    local line up secs frac
    MONO_MS=""
    [[ -r /proc/uptime ]] || return 1
    IFS= read -r line < /proc/uptime || return 1
    up="${line%% *}"
    secs="${up%%.*}"
    if [[ "$up" == "$secs" ]]; then
        frac="000"
    else
        frac="${up#*.}"
        frac="${frac:0:3}"
        while [[ ${#frac} -lt 3 ]]; do
            frac="${frac}0"
        done
    fi
    [[ "$secs" =~ ^[0-9]+$ && "$frac" =~ ^[0-9]{3}$ ]] || return 1
    MONO_MS=$((secs * 1000 + 10#$frac))
}

# Record MONO_MS at path. A failed write leaves the file unused; it must not
# abort the script (set -e) or change the exit status Java already produced.
write_stamp() {
    local dest="$1"
    mono_ms || return 1
    printf '%s\n' "$MONO_MS" >"$dest" 2>/dev/null || return 1
}

# True once the server has logged that it is shutting down. A second "stop"
# after this can error, so callers must not write one.
shutdown_logged() {
    local log_file="$DATA_DIR/logs/latest.log"
    # Paper logs "Stopping the server". "Stopping server" is the older line.
    [[ -f "$log_file" ]] && grep -q -E 'Stopping the server|Stopping server|Saving players|Saving worlds|All dimensions are saved' "$log_file" 2>/dev/null
}

# One "stop". mkdir is atomic across the trap and the watcher.
send_stop_once() {
    if mkdir "$STOP_LOCK" 2>/dev/null; then
        write_stamp "$STOP_LOCK/at" || true
        # "stop" runs the normal server shutdown, which saves the world.
        # A closed FIFO is EPIPE. || true keeps that off the exit status.
        printf 'stop\n' >"$FIFO" || true
        return 0
    fi
    return 1
}

# Invoked from the SIGTERM/SIGINT trap. Shellcheck does not see that use.
# shellcheck disable=SC2317,SC2329
request_stop() {
    STOP_REQUESTED=1
    touch "$STOP_FLAG" || true
    # Before "Done (", remember the signal. 26.4 drops a console command
    # written during startup, and the watcher sends it when the server is ready.
    if server_is_ready; then
        send_stop_once || true
    fi
}

# The first "stop" can still race the console opening on the "Done (" line.
# Write it once more if the JVM is alive and has not started shutdown.
maybe_retry_stop() {
    [[ -d "$STOP_LOCK" ]] || return 0
    [[ -d "${STOP_LOCK}.retry" ]] && return 0
    if shutdown_logged; then
        mkdir "${STOP_LOCK}.retry" 2>/dev/null || true
        return 0
    fi
    [[ -f "$STOP_LOCK/at" ]] || return 0
    local sent_at now delta
    sent_at=$(<"$STOP_LOCK/at") || true
    mono_ms || return 0
    now=$MONO_MS
    if [[ ! "$sent_at" =~ ^[0-9]+$ || ! "$now" =~ ^[0-9]+$ ]]; then
        return 0
    fi
    delta=$((now - sent_at))
    # Negative, or more than a minute, is a bad sample (short read, or the
    # boot clock moved). Refresh it instead of sending a second "stop".
    if [[ "$delta" -lt 0 || "$delta" -gt 60000 ]]; then
        printf '%s\n' "$now" >"$STOP_LOCK/at" 2>/dev/null || true
        return 0
    fi
    if [[ "$delta" -lt $((STOP_RETRY_SECONDS * 1000)) ]]; then
        return 0
    fi
    if [[ -z "$JAVA_PID" ]] || ! kill -0 "$JAVA_PID" 2>/dev/null; then
        return 0
    fi
    # Shutdown may have been logged while the clock was read.
    if shutdown_logged; then
        mkdir "${STOP_LOCK}.retry" 2>/dev/null || true
        return 0
    fi
    if mkdir "${STOP_LOCK}.retry" 2>/dev/null; then
        if shutdown_logged; then
            return 0
        fi
        printf 'stop\n' >"$FIFO" || true
    fi
}

# Runs until Java exits. Delivers a stop that arrived during boot, then
# retries once if that command was ignored.
watch_until_ready() {
    while true; do
        if [[ -n "$JAVA_PID" ]] && ! kill -0 "$JAVA_PID" 2>/dev/null; then
            return 0
        fi
        if server_is_ready && [[ -f "$STOP_FLAG" ]]; then
            send_stop_once || true
        fi
        maybe_retry_stop || true
        # Idle servers do not need a tight poll. The trap writes "stop"
        # itself once the server is ready. The short poll is for boot and
        # for the single retry.
        if [[ -f "$READY_FLAG" && ! -f "$STOP_FLAG" ]]; then
            sleep "$IDLE_POLL_SECONDS"
        else
            sleep "$STOP_POLL_SECONDS"
        fi
    done
}

trap request_stop TERM INT

java "${flags[@]}" -jar "$MC_HOME/paper.jar" --nogui <"$FIFO" &
JAVA_PID=$!

# SIGTERM before this point is stored in STOP_FLAG. Do not write "stop"
# here: 26.4 would drop it. The watcher writes it after "Done (".
watch_until_ready &
WATCHER_PID=$!

set +e
wait "$JAVA_PID"
status=$?
set -e

# SIGTERM/SIGINT interrupts wait while Java is still saving, or while it is
# still starting and "stop" has not been sent yet. Keep waiting across
# repeated signals so a clean exit is what Docker observes inside the stop
# grace period.
while [[ "$STOP_REQUESTED" -eq 1 ]] && kill -0 "$JAVA_PID" 2>/dev/null; do
    set +e
    wait "$JAVA_PID"
    status=$?
    set -e
done

if [[ -n "$WATCHER_PID" ]]; then
    kill "$WATCHER_PID" 2>/dev/null || true
    wait "$WATCHER_PID" 2>/dev/null || true
    WATCHER_PID=""
fi
cleanup_holder
exit "$status"
