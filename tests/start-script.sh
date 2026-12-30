#!/usr/bin/env bash
# Regression checks for scripts/start.sh:
# - Must run under macOS stock /bin/bash 3.2 (no Bash 4+ ${var^^} expansion)
# - Must parse pre-release/EA JDK version strings (e.g. "25-ea") without
#   crashing the numeric version comparison.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORK_DIR="$(mktemp -d)"
cleanup() {
    rm -rf "$WORK_DIR"
}
trap cleanup EXIT

fail() {
    echo "start-script: $*" >&2
    exit 1
}

# Stage an isolated copy of scripts/ beside a fake server/ directory so we never
# touch the repository's own server/ files.
mkdir -p "$WORK_DIR/scripts" "$WORK_DIR/server" "$WORK_DIR/fakebin"
cp "$ROOT_DIR/scripts/start.sh" "$ROOT_DIR/scripts/jvm-opts.sh" "$WORK_DIR/scripts/"
chmod +x "$WORK_DIR/scripts/start.sh" "$WORK_DIR/scripts/jvm-opts.sh"
printf '26.3-278\n' > "$WORK_DIR/server/.paper-version"
printf 'eula=true\n' > "$WORK_DIR/server/eula.txt"
: > "$WORK_DIR/server/paper.jar"

cat > "$WORK_DIR/fakebin/java" <<'EOF'
#!/bin/sh
if [ "${1:-}" = "-version" ]; then
    if [ "${FAKE_JAVA_VER:-}" = "25-ea" ]; then
        echo "Picked up JAVA_TOOL_OPTIONS: -Xmx1g" >&2
        echo 'WARNING: Unsupported class file version "21"' >&2
    elif [ "${FAKE_JAVA_VER:-}" = "diag-only" ]; then
        echo 'Picked up JAVA_TOOL_OPTIONS: -Dfoo="25"' >&2
        exit 1
    elif [ "${FAKE_JAVA_VER:-}" = "diag-digits" ]; then
        echo '2026-12-29 ERROR: failed to start JVM' >&2
        exit 1
    fi
    printf 'openjdk version "%s" 2025-09-16\n' "${FAKE_JAVA_VER:-25.0.1}" >&2
    echo 'OpenJDK Runtime Environment (build 25)' >&2
    exit 0
fi
printf '%s\n' "$*" > "${FAKE_JAVA_ARGS:?}"
exit 0
EOF
chmod +x "$WORK_DIR/fakebin/java"

BASH_BIN="/bin/bash"
if [[ ! -x "$BASH_BIN" ]]; then
    BASH_BIN="$(command -v bash)"
fi

# Test 1: Standard Java 25 version string under stock /bin/bash (catches Bash 4+ ${GC_TYPE^^}).
args_log="$WORK_DIR/java-args.txt"
out="$(
    JAVA_HOME="" \
    PATH="$WORK_DIR/fakebin:$PATH" \
    FAKE_JAVA_VER="25.0.1" \
    FAKE_JAVA_ARGS="$args_log" \
    GC_TYPE=g1gc \
    "$BASH_BIN" "$WORK_DIR/scripts/start.sh" 2>&1
)" || fail "scripts/start.sh failed on 25.0.1 under ${BASH_BIN}: ${out}"

grep -q 'Using Java 25 ' <<<"$out" || fail "did not parse major version 25 from 25.0.1: ${out}"
grep -q 'GC: G1GC' <<<"$out" || fail "expected uppercased GC label in output: ${out}"
[[ -s "$args_log" ]] || fail "fake java was not invoked"
grep -q -- '-jar paper.jar --nogui' "$args_log" || fail "unexpected java invocation: $(cat "$args_log")"

# Test 2: Diagnostic followed by pre-release/EA version string ("25-ea") must parse major version 25.
rm -f "$WORK_DIR/server/server.pid" "$args_log"
out="$(
    JAVA_HOME="" \
    PATH="$WORK_DIR/fakebin:$PATH" \
    FAKE_JAVA_VER="25-ea" \
    FAKE_JAVA_ARGS="$args_log" \
    GC_TYPE=zgc \
    "$BASH_BIN" "$WORK_DIR/scripts/start.sh" 2>&1
)" || fail "scripts/start.sh failed on 25-ea under ${BASH_BIN}: ${out}"

grep -q 'Using Java 25 ' <<<"$out" || fail "did not parse major version 25 from 25-ea: ${out}"
grep -q 'GC: ZGC' <<<"$out" || fail "expected uppercased GC label ZGC in output: ${out}"
[[ -s "$args_log" ]] || fail "fake java was not invoked for 25-ea"

# Test 3: Invalid / non-numeric java -version fails cleanly with a helpful error.
rm -f "$WORK_DIR/server/server.pid"
rc=0
bad_out="$(
    JAVA_HOME="" \
    PATH="$WORK_DIR/fakebin:$PATH" \
    FAKE_JAVA_VER="unknown" \
    FAKE_JAVA_ARGS="$args_log" \
    "$BASH_BIN" "$WORK_DIR/scripts/start.sh" 2>&1
)" || rc=$?
[[ "$rc" -ne 0 ]] || fail "expected non-zero exit for unparseable Java version"
grep -q 'Unable to determine Java major version' <<<"$bad_out" \
    || fail "expected clean parse error for unknown Java version: ${bad_out}"

# Test 4: Diagnostic-only output with quoted digits and no version banner must fail.
rm -f "$WORK_DIR/server/server.pid" "$args_log"
rc=0
diag_out="$(
    JAVA_HOME="" \
    PATH="$WORK_DIR/fakebin:$PATH" \
    FAKE_JAVA_VER="diag-only" \
    FAKE_JAVA_ARGS="$args_log" \
    "$BASH_BIN" "$WORK_DIR/scripts/start.sh" 2>&1
)" || rc=$?
[[ "$rc" -ne 0 ]] || fail "expected non-zero exit for diagnostic-only Java output with quoted digits"
grep -q 'Unable to determine Java major version' <<<"$diag_out" \
    || fail "expected clean parse error for diagnostic-only Java output: ${diag_out}"
[[ ! -s "$args_log" ]] || fail "fake java should not have been launched on diagnostic-only output"

# Test 5: Diagnostic-only output starting with digits and no version banner must fail.
rm -f "$WORK_DIR/server/server.pid" "$args_log"
rc=0
diag_digits_out="$(
    JAVA_HOME="" \
    PATH="$WORK_DIR/fakebin:$PATH" \
    FAKE_JAVA_VER="diag-digits" \
    FAKE_JAVA_ARGS="$args_log" \
    "$BASH_BIN" "$WORK_DIR/scripts/start.sh" 2>&1
)" || rc=$?
[[ "$rc" -ne 0 ]] || fail "expected non-zero exit for diagnostic-only Java output starting with digits"
grep -q 'Unable to determine Java major version' <<<"$diag_digits_out" \
    || fail "expected clean parse error for digit-prefixed diagnostic output: ${diag_digits_out}"
[[ ! -s "$args_log" ]] || fail "fake java should not have been launched on digit-prefixed diagnostic output"

# Test 6: Legacy Java 8 version string ("1.8.0_402") must report major version 8, not 1.
rm -f "$WORK_DIR/server/server.pid" "$args_log"
rc=0
java8_out="$(
    JAVA_HOME="" \
    PATH="$WORK_DIR/fakebin:$PATH" \
    FAKE_JAVA_VER="1.8.0_402" \
    FAKE_JAVA_ARGS="$args_log" \
    "$BASH_BIN" "$WORK_DIR/scripts/start.sh" 2>&1
)" || rc=$?
[[ "$rc" -ne 0 ]] || fail "expected non-zero exit for Java 8 (1.8.0_402)"
grep -q 'Found Java 8' <<<"$java8_out" \
    || fail "expected 'Found Java 8' for 1.8.0_402, got: ${java8_out}"
[[ ! -s "$args_log" ]] || fail "fake java should not have been launched on Java 8"

# Static portability guard: no Bash 4+ case-modification expansions in start.sh.
if grep -Eq '\$\{[A-Za-z_][A-Za-z0-9_]*(\^\^|,,|\^|,)\}' < <(grep -v '^[[:space:]]*#' "$ROOT_DIR/scripts/start.sh"); then
    fail "scripts/start.sh contains Bash 4+ case-modification expansion"
fi

echo "start.sh checks passed"
