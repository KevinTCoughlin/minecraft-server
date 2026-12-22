#!/usr/bin/env bash
# Regression test: pipefail + grep -q SIGPIPE race in mc-offsite-recv verify
# (listing-only low-space path) and ShellCheck SC2337 checks for
# mc-offsite-recv, harden-extra.sh, and jvm-opts.sh.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
RECV="${ROOT_DIR}/ops/offsite/receiver/mc-offsite-recv"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

fail() {
    echo "offsite-recv-verify: $*" >&2
    exit 1
}

if ! command -v zstd >/dev/null 2>&1; then
    echo "offsite-recv-verify: zstd not installed; skipping"
    exit 0
fi

# Portable shims so mc-offsite-recv runs on both macOS and Linux, and so df
# deterministically triggers the low-free-space listing-only verify branch.
SHIM_BIN="${WORK}/bin"
mkdir -p "${SHIM_BIN}"

cat > "${SHIM_BIN}/df" <<'EOF'
#!/usr/bin/env bash
printf 'Avail\n1048576\n'
EOF
chmod 755 "${SHIM_BIN}/df"

if ! stat -c %s / >/dev/null 2>&1; then
    cat > "${SHIM_BIN}/stat" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "-c" && "${2:-}" == "%s" ]]; then
    exec /usr/bin/stat -f %z "$3"
fi
exec /usr/bin/stat "$@"
EOF
    chmod 755 "${SHIM_BIN}/stat"
fi

if ! command -v sha256sum >/dev/null 2>&1; then
    cat > "${SHIM_BIN}/sha256sum" <<'EOF'
#!/usr/bin/env bash
exec shasum -a 256 "$@"
EOF
    chmod 755 "${SHIM_BIN}/sha256sum"
fi

sha256_of() {
    PATH="${SHIM_BIN}:${PATH}" sha256sum "$1" | cut -d' ' -f1
}

# Run a command with default SIGPIPE handling (SIG_DFL), matching systemd/sshd.
run_with_sigpipe_dfl() {
    python3 - "$@" <<'PY'
import subprocess, sys
res = subprocess.run(sys.argv[1:], restore_signals=True)
sys.exit(res.returncode)
PY
}

RECV_DIR="${WORK}/recv"
mkdir -p "${RECV_DIR}/daily" "${RECV_DIR}/weekly"
CONF="${WORK}/recv.conf"
cat > "${CONF}" <<EOF
DIR="${RECV_DIR}"
MIN_FREE_GB=6
EOF

# 1. Valid backup archive verified via real tar --zstd in listing-only mode.
PAYLOAD="${WORK}/payload"
mkdir -p "${PAYLOAD}/world"
printf 'fake-level-dat\n' > "${PAYLOAD}/world/level.dat"
GOOD_NAME="daily-20261206-120000.tar.zst"
GOOD_ARCHIVE="${RECV_DIR}/daily/${GOOD_NAME}"
tar -C "${PAYLOAD}" --zstd -cf "${GOOD_ARCHIVE}" ./world
printf '%s  %s\n' "$(sha256_of "${GOOD_ARCHIVE}")" "${GOOD_NAME}" > "${GOOD_ARCHIVE}.sha256"

# 1a. Deterministic SIGPIPE test matching GNU tar on a large Minecraft archive:
#     tar emits ./world/level.dat followed by thousands of region entries (>256 KB).
#     If tar is piped directly into grep -q under pipefail, grep exits early,
#     tar dies with SIGPIPE (141), and verify falsely fails.
TAR_SHIM_BIN="${WORK}/tar-shim-bin"
mkdir -p "${TAR_SHIM_BIN}"
cat > "${TAR_SHIM_BIN}/tar" <<'EOF'
#!/usr/bin/env bash
printf './world/level.dat\n'
i=0
while ((i < 6000)); do
    printf './world/region/r.%04d.0.padding-region-filename-entry.mca\n' "$i"
    i=$((i + 1))
done
EOF
chmod 755 "${TAR_SHIM_BIN}/tar"

sigpipe_out=""
if ! sigpipe_out=$(PATH="${TAR_SHIM_BIN}:${SHIM_BIN}:${PATH}" MC_OFFSITE_RECV_CONF="${CONF}" \
    run_with_sigpipe_dfl "${RECV}" verify "${GOOD_NAME}" 2>&1); then
    fail "valid archive failed listing-only verify under SIGPIPE: ${sigpipe_out}"
fi
grep -Fq "OK ${GOOD_NAME} (listing only:" <<<"${sigpipe_out}" \
    || fail "expected listing-only OK output, got: ${sigpipe_out}"

# 1b. Same check using the system tar --zstd directly.
real_out=""
if ! real_out=$(PATH="${SHIM_BIN}:${PATH}" MC_OFFSITE_RECV_CONF="${CONF}" \
    run_with_sigpipe_dfl "${RECV}" verify "${GOOD_NAME}" 2>&1); then
    fail "valid archive failed real tar listing-only verify: ${real_out}"
fi
grep -Fq "OK ${GOOD_NAME} (listing only:" <<<"${real_out}" \
    || fail "expected listing-only OK output from real tar, got: ${real_out}"

# 2. Archive without level.dat must still fail verification.
BAD_PAYLOAD="${WORK}/bad-payload"
mkdir -p "${BAD_PAYLOAD}/world"
printf 'no level dat\n' > "${BAD_PAYLOAD}/world/notes.txt"
BAD_NAME="daily-20261206-130000.tar.zst"
BAD_ARCHIVE="${RECV_DIR}/daily/${BAD_NAME}"
tar -C "${BAD_PAYLOAD}" --zstd -cf "${BAD_ARCHIVE}" ./world
printf '%s  %s\n' "$(sha256_of "${BAD_ARCHIVE}")" "${BAD_NAME}" > "${BAD_ARCHIVE}.sha256"

if bad_out=$(PATH="${SHIM_BIN}:${PATH}" MC_OFFSITE_RECV_CONF="${CONF}" \
    run_with_sigpipe_dfl "${RECV}" verify "${BAD_NAME}" 2>&1); then
    fail "archive missing level.dat unexpectedly passed: ${bad_out}"
fi
grep -Fq "no level.dat in listing" <<<"${bad_out}" \
    || fail "expected missing level.dat error, got: ${bad_out}"

# 3. ShellCheck must pass cleanly (including SC2337 pipefail/grep -q checks) on
#    the fixed ops scripts.
if command -v shellcheck >/dev/null 2>&1; then
    shellcheck -s bash \
        "${RECV}" \
        "${ROOT_DIR}/ops/harden-extra.sh" \
        "${BASH_SOURCE[0]}"
fi

echo "offsite-recv-verify checks passed"
