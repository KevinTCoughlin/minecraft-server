#!/usr/bin/env bash
# Regression checks for setup.sh:
# - Must parse Java version when JAVA_TOOL_OPTIONS/_JAVA_OPTIONS emits a
#   "Picked up ..." diagnostic line before the version line.
# - Must reach its explicit error message on unparseable Java version output
#   instead of aborting silently under set -euo pipefail.
# - Must avoid pipefail SIGPIPE on vendor detection and pass shellcheck cleanly.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORK_DIR="$(mktemp -d)"
cleanup() {
    rm -rf "$WORK_DIR"
}
trap cleanup EXIT

fail() {
    echo "setup-script: $*" >&2
    exit 1
}

# Stage an isolated copy of setup.sh with stubbed scripts/update-paper.sh and server/.
mkdir -p "$WORK_DIR/scripts" "$WORK_DIR/server" "$WORK_DIR/fakebin"
cp "$ROOT_DIR/setup.sh" "$WORK_DIR/setup.sh"
chmod +x "$WORK_DIR/setup.sh"
printf '26.3-278\n' > "$WORK_DIR/server/.paper-version"

cat > "$WORK_DIR/scripts/update-paper.sh" <<'EOF'
#!/usr/bin/env bash
echo "stub update-paper invoked"
exit 0
EOF
chmod +x "$WORK_DIR/scripts/update-paper.sh"

cat > "$WORK_DIR/fakebin/java" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "-version" ]]; then
    if [[ -n "${FAKE_JAVA_PREFIX:-}" ]]; then
        printf '%s\n' "$FAKE_JAVA_PREFIX" >&2
    fi
    if [[ -n "${FAKE_JAVA_RAW:-}" ]]; then
        printf '%s\n' "$FAKE_JAVA_RAW" >&2
        exit 0
    fi
    printf 'openjdk version "%s" 2025-10-21 LTS\n' "${FAKE_JAVA_VER:-25.0.1}" >&2
    printf 'OpenJDK Runtime Environment Temurin-%s+8 (build %s+8-LTS)\n' "${FAKE_JAVA_VER:-25.0.1}" "${FAKE_JAVA_VER:-25.0.1}" >&2
    if [[ "${FAKE_JAVA_PAD_RUNTIME:-0}" == "1" ]]; then
        i=0
        while ((i < 4000)); do
            printf 'OpenJDK Runtime extra padding line %04d aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa\n' "$i" >&2
            i=$((i + 1))
        done
    fi
    exit 0
fi
exit 0
EOF
chmod +x "$WORK_DIR/fakebin/java"

# Run with default SIGPIPE handling (SIG_DFL).
run_setup() {
    python3 - "$WORK_DIR/setup.sh" "$@" <<'PY'
import os, subprocess, sys
script = sys.argv[1]
env = os.environ.copy()
for kv in sys.argv[2:]:
    k, v = kv.split("=", 1)
    env[k] = v
res = subprocess.run(["bash", script], env=env, restore_signals=True,
                     stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
sys.stdout.write(res.stdout)
sys.exit(res.returncode)
PY
}

# Test 1: "Picked up JAVA_TOOL_OPTIONS" and quoted version diagnostics before openjdk version line.
rm -f "$WORK_DIR/server/eula.txt"
rc=0
out="$(run_setup \
    "PATH=$WORK_DIR/fakebin:$PATH" \
    "FAKE_JAVA_PREFIX=Picked up JAVA_TOOL_OPTIONS: -XX:+UseCompactObjectHeaders
WARNING: Unsupported class file version \"21\"" \
    "FAKE_JAVA_VER=25.0.1")" || rc=$?
[[ "$rc" -eq 0 ]] || fail "setup.sh failed when diagnostics precede version (rc=${rc}): ${out}"
grep -Fq 'Java 25 detected' <<<"$out" || fail "did not detect Java 25 across startup diagnostics: ${out}"
grep -Fq 'Using Eclipse Temurin' <<<"$out" || fail "did not detect Temurin vendor: ${out}"
grep -Fq 'eula=true' "$WORK_DIR/server/eula.txt" || fail "eula.txt was not written"

# Test 2: Unparseable java -version output must print explicit error instead of
# aborting silently at grep under set -euo pipefail.
rc=0
bad_out="$(run_setup \
    "PATH=$WORK_DIR/fakebin:$PATH" \
    "FAKE_JAVA_RAW=custom-jdk without quoted version")" || rc=$?
[[ "$rc" -ne 0 ]] || fail "expected non-zero exit for unparseable java -version"
grep -Fq 'Unable to determine Java major version' <<<"$bad_out" \
    || fail "expected explicit parse error message, got: ${bad_out}"

# Test 3: Large runtime output must not fail Temurin check via SIGPIPE under pipefail.
rc=0
pad_out="$(run_setup \
    "PATH=$WORK_DIR/fakebin:$PATH" \
    "FAKE_JAVA_VER=25-ea" \
    "FAKE_JAVA_PAD_RUNTIME=1")" || rc=$?
[[ "$rc" -eq 0 ]] || fail "setup.sh failed with large runtime output (rc=${rc}): ${pad_out}"
grep -Fq 'Java 25 detected' <<<"$pad_out" || fail "did not detect Java 25 from 25-ea: ${pad_out}"
grep -Fq 'Using Eclipse Temurin' <<<"$pad_out" || fail "Temurin check failed under SIGPIPE: ${pad_out}"

# Test 4: Too-old Java version is rejected cleanly.
rc=0
old_out="$(run_setup \
    "PATH=$WORK_DIR/fakebin:$PATH" \
    "FAKE_JAVA_VER=21.0.5")" || rc=$?
[[ "$rc" -ne 0 ]] || fail "expected non-zero exit for Java 21 on Paper 26.3"
grep -Fq 'Java 25+ required (found Java 21)' <<<"$old_out" \
    || fail "unexpected message for Java 21: ${old_out}"

# Test 5: Diagnostic-only output starting with digits and no version banner must fail.
rc=0
diag_out="$(run_setup \
    "PATH=$WORK_DIR/fakebin:$PATH" \
    "FAKE_JAVA_RAW=2026-12-29 ERROR: failed to start JVM")" || rc=$?
[[ "$rc" -ne 0 ]] || fail "expected non-zero exit for diagnostic-only java -version starting with digits"
grep -Fq 'Unable to determine Java major version' <<<"$diag_out" \
    || fail "expected explicit parse error for digit-prefixed diagnostic output, got: ${diag_out}"

if command -v shellcheck >/dev/null 2>&1; then
    shellcheck -s bash "$ROOT_DIR/setup.sh" "${BASH_SOURCE[0]}"
fi

echo "setup.sh checks passed"
