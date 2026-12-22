#!/usr/bin/env bash
# Regression tests for deploy/bin/mc-restore-test:
#   - reject path-traversal level-name values in server.properties
#   - accept CRLF-terminated and duplicate level-name lines
#   - select newest backup by mtime even when MC_BACKUP_DIR contains spaces
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCRIPT="${ROOT_DIR}/deploy/bin/mc-restore-test"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

fail() {
    echo "restore-test: $*" >&2
    exit 1
}

if ! command -v zstd >/dev/null 2>&1 || ! command -v jq >/dev/null 2>&1 || ! command -v python3 >/dev/null 2>&1; then
    echo "restore-test: zstd, jq, or python3 not installed; skipping"
    exit 0
fi

if ! readlink -f "$SCRIPT" >/dev/null 2>&1; then
    echo "restore-test: readlink -f unavailable; skipping"
    exit 0
fi

# Portable shims so deploy/bin/mc-restore-test runs on both macOS and Linux.
SHIM_BIN="${WORK}/bin"
mkdir -p "${SHIM_BIN}"

if ! stat -c %Y / >/dev/null 2>&1; then
    cat > "${SHIM_BIN}/stat" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "-c" && "${2:-}" == "%Y" ]]; then
    exec /usr/bin/stat -f %m "$3"
fi
exec /usr/bin/stat "$@"
EOF
    chmod 755 "${SHIM_BIN}/stat"
fi

if ! date -Is >/dev/null 2>&1; then
    cat > "${SHIM_BIN}/date" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "-Is" ]]; then
    exec /bin/date +%Y-%m-%dT%H:%M:%S%z
fi
exec /bin/date "$@"
EOF
    chmod 755 "${SHIM_BIN}/date"
fi

make_jar() {
    local dest="$1"
    python3 - "$dest" <<'PY'
import sys, zipfile
with zipfile.ZipFile(sys.argv[1], "w") as zf:
    zf.writestr("plugin.yml", "name: TestPlugin\nversion: 1.0.0\nmain: test.Main\n")
PY
}

make_backup() {
    local payload_dir="$1"
    local archive="$2"
    mkdir -p "${payload_dir}/plugins"
    printf '[]\n' > "${payload_dir}/whitelist.json"
    printf '[]\n' > "${payload_dir}/ops.json"
    make_jar "${payload_dir}/plugins/test.jar"
    tar -C "${payload_dir}" --zstd -cf "${archive}" .
}

run_restore_test() {
    local backup_dir="$1"
    local state_home="$2"
    local tmp_dir="$3"
    HOME="${WORK}/home" \
        XDG_STATE_HOME="${state_home}" \
        MC_BACKUP_DIR="${backup_dir}" \
        MC_WORLD="dev" \
        TMPDIR="${tmp_dir}" \
        PATH="${SHIM_BIN}:${PATH}" \
        "${SCRIPT}"
}

mkdir -p "${WORK}/home"

# 1. Path traversal in server.properties must be rejected rather than validating
#    a world directory located outside the extracted scratch directory.
TRAV_TMP="${WORK}/trav-tmp"
mkdir -p "${TRAV_TMP}/outside-world/region"
printf 'fake-nbt' | gzip -c > "${TRAV_TMP}/outside-world/level.dat"
printf 'region-data' > "${TRAV_TMP}/outside-world/region/r.0.0.mca"

TRAV_PAYLOAD="${WORK}/trav-payload"
TRAV_BACKUPS="${WORK}/trav-backups"
TRAV_STATE="${WORK}/trav-state"
mkdir -p "${TRAV_PAYLOAD}" "${TRAV_BACKUPS}" "${TRAV_STATE}"
printf 'level-name=../outside-world\n' > "${TRAV_PAYLOAD}/server.properties"
make_backup "${TRAV_PAYLOAD}" "${TRAV_BACKUPS}/daily-20261222-100000.tar.zst"

if trav_out=$(run_restore_test "${TRAV_BACKUPS}" "${TRAV_STATE}" "${TRAV_TMP}" 2>&1); then
    fail "mc-restore-test accepted path-traversal level-name: ${trav_out}"
fi
grep -Fq "unsafe level-name" <<<"${trav_out}" \
    || fail "expected unsafe level-name error, got: ${trav_out}"
grep -Fq "unsafe level-name" "${TRAV_STATE}/mc-restore-test/last" \
    || fail "state file did not record unsafe level-name failure"

# 2. CRLF-terminated level-name lines in server.properties must succeed.
CRLF_PAYLOAD="${WORK}/crlf-payload"
CRLF_BACKUPS="${WORK}/crlf-backups"
CRLF_STATE="${WORK}/crlf-state"
CRLF_TMP="${WORK}/crlf-tmp"
mkdir -p "${CRLF_PAYLOAD}/world/region" "${CRLF_BACKUPS}" "${CRLF_STATE}" "${CRLF_TMP}"
printf 'level-name=world\r\n' > "${CRLF_PAYLOAD}/server.properties"
printf 'fake-nbt' | gzip -c > "${CRLF_PAYLOAD}/world/level.dat"
printf 'region-data' > "${CRLF_PAYLOAD}/world/region/r.0.0.mca"
make_backup "${CRLF_PAYLOAD}" "${CRLF_BACKUPS}/daily-20261222-110000.tar.zst"

if ! crlf_out=$(run_restore_test "${CRLF_BACKUPS}" "${CRLF_STATE}" "${CRLF_TMP}" 2>&1); then
    fail "mc-restore-test rejected CRLF level-name: ${crlf_out}"
fi
grep -Fq "OK daily-20261222-110000.tar.zst " <<<"${crlf_out}" \
    || fail "expected OK output for CRLF level-name, got: ${crlf_out}"
grep -Eq "level=world regions=[[:space:]]*1 jars=1" <<<"${crlf_out}" \
    || fail "expected parsed level=world for CRLF level-name, got: ${crlf_out}"

# 3. Duplicate level-name lines use the first entry, and MC_BACKUP_DIR with
#    spaces picks the newest backup across daily-* and pre-update-*.
DUP_PAYLOAD="${WORK}/dup-payload"
DUP_BACKUPS="${WORK}/backups with spaces"
DUP_STATE="${WORK}/dup-state"
DUP_TMP="${WORK}/dup-tmp"
mkdir -p "${DUP_PAYLOAD}/world/region" "${DUP_BACKUPS}" "${DUP_STATE}" "${DUP_TMP}"
printf 'level-name=world\nlevel-name=other\n' > "${DUP_PAYLOAD}/server.properties"
printf 'fake-nbt' | gzip -c > "${DUP_PAYLOAD}/world/level.dat"
printf 'region-data' > "${DUP_PAYLOAD}/world/region/r.0.0.mca"
make_backup "${DUP_PAYLOAD}" "${DUP_BACKUPS}/daily-20261222-090000.tar.zst"
touch -t 202612220900 "${DUP_BACKUPS}/daily-20261222-090000.tar.zst"
make_backup "${DUP_PAYLOAD}" "${DUP_BACKUPS}/pre-update-20261222-120000.tar.zst"
touch -t 202612221200 "${DUP_BACKUPS}/pre-update-20261222-120000.tar.zst"

if ! dup_out=$(run_restore_test "${DUP_BACKUPS}" "${DUP_STATE}" "${DUP_TMP}" 2>&1); then
    fail "mc-restore-test failed on duplicate level-name / spaced dir: ${dup_out}"
fi
grep -Fq "OK pre-update-20261222-120000.tar.zst " <<<"${dup_out}" \
    || fail "expected newest pre-update archive to be tested, got: ${dup_out}"
grep -Eq "level=world regions=[[:space:]]*1 jars=1" <<<"${dup_out}" \
    || fail "expected first level-name=world, got: ${dup_out}"

echo "Restore test checks passed"
