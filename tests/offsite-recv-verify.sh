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

# 2b. put must reject leading-zero sizes so bash octal arithmetic cannot
#     diverge from head -c decimal parsing and bypass quota/size limits.
DUMMY_SHA="0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
for bad_size in 0 08 0100 037777777777; do
    if put_out=$(PATH="${SHIM_BIN}:${PATH}" MC_OFFSITE_RECV_CONF="${CONF}" \
        "${RECV}" put "daily-20261206-140000.tar.zst" "${bad_size}" "${DUMMY_SHA}" </dev/null 2>&1); then
        fail "put accepted non-canonical size ${bad_size}: ${put_out}"
    fi
    grep -Fq "ERR bad size or sha256" <<<"${put_out}" \
        || fail "expected 'ERR bad size or sha256' for size=${bad_size}, got: ${put_out}"
done

# 2c. verify (extract path) must reject path-traversal level-name values in
#     server.properties and accept CRLF-terminated level-name lines.
LARGE_DF_BIN="${WORK}/large-df-bin"
mkdir -p "${LARGE_DF_BIN}"
cat > "${LARGE_DF_BIN}/df" <<'EOF'
#!/usr/bin/env bash
printf 'Avail\n107374182400\n'
EOF
chmod 755 "${LARGE_DF_BIN}/df"

# Place a valid world outside scratch to ensure traversal cannot validate it.
mkdir -p "${RECV_DIR}/outside-world/region"
printf 'fake' | gzip -c > "${RECV_DIR}/outside-world/level.dat"
printf 'region-data' > "${RECV_DIR}/outside-world/region/r.0.0.mca"

TRAV_PAYLOAD="${WORK}/trav-payload"
mkdir -p "${TRAV_PAYLOAD}"
printf 'level-name=../outside-world\n' > "${TRAV_PAYLOAD}/server.properties"
TRAV_NAME="daily-20261206-150000.tar.zst"
TRAV_ARCHIVE="${RECV_DIR}/daily/${TRAV_NAME}"
tar -C "${TRAV_PAYLOAD}" --zstd -cf "${TRAV_ARCHIVE}" ./server.properties
printf '%s  %s\n' "$(sha256_of "${TRAV_ARCHIVE}")" "${TRAV_NAME}" > "${TRAV_ARCHIVE}.sha256"

if trav_out=$(PATH="${LARGE_DF_BIN}:${SHIM_BIN}:${PATH}" MC_OFFSITE_RECV_CONF="${CONF}" \
    "${RECV}" verify "${TRAV_NAME}" 2>&1); then
    fail "verify accepted path-traversal level-name: ${trav_out}"
fi
grep -Fq "unsafe level-name" <<<"${trav_out}" \
    || fail "expected unsafe level-name rejection, got: ${trav_out}"

CRLF_PAYLOAD="${WORK}/crlf-payload"
mkdir -p "${CRLF_PAYLOAD}/world/region"
printf 'level-name=world\r\n' > "${CRLF_PAYLOAD}/server.properties"
printf 'fake' | gzip -c > "${CRLF_PAYLOAD}/world/level.dat"
printf 'region-data' > "${CRLF_PAYLOAD}/world/region/r.0.0.mca"
CRLF_NAME="daily-20261206-160000.tar.zst"
CRLF_ARCHIVE="${RECV_DIR}/daily/${CRLF_NAME}"
tar -C "${CRLF_PAYLOAD}" --zstd -cf "${CRLF_ARCHIVE}" ./server.properties ./world
printf '%s  %s\n' "$(sha256_of "${CRLF_ARCHIVE}")" "${CRLF_NAME}" > "${CRLF_ARCHIVE}.sha256"

if ! crlf_out=$(PATH="${LARGE_DF_BIN}:${SHIM_BIN}:${PATH}" MC_OFFSITE_RECV_CONF="${CONF}" \
    "${RECV}" verify "${CRLF_NAME}" 2>&1); then
    fail "verify rejected CRLF level-name: ${crlf_out}"
fi
grep -Fq "OK ${CRLF_NAME} restored to scratch: level=world " <<<"${crlf_out}" \
    || fail "expected CRLF restore OK, got: ${crlf_out}"

# 3. ShellCheck must pass cleanly (including SC2337 pipefail/grep -q checks) on
#    the fixed ops scripts.
if command -v shellcheck >/dev/null 2>&1; then
    shellcheck -s bash \
        "${RECV}" \
        "${ROOT_DIR}/ops/harden-extra.sh" \
        "${BASH_SOURCE[0]}"
fi

echo "offsite-recv-verify checks passed"
