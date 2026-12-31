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

# 2d. Weekly promotion across a DST spring-forward boundary (6 calendar days
#     apart in America/Los_Angeles: 2026-03-06 -> 2026-03-12) must use UTC
#     calendar midnights (518400s = 6d), not local wall-clock seconds (514800s = 5.96d).
DST_BIN="${WORK}/dst-bin"
mkdir -p "${DST_BIN}"
cat > "${DST_BIN}/date" <<'EOF'
#!/usr/bin/env bash
if [[ "$*" == *"-d "* && "$*" == *"+%s"* ]]; then
    python3 - "$@" <<'PY'
import datetime, os, sys, zoneinfo
args = sys.argv[1:]
utc = "-u" in args
idx = args.index("-d")
raw = args[idx + 1]
dt = datetime.datetime.strptime(raw, "%Y%m%d")
if utc:
    dt = dt.replace(tzinfo=datetime.timezone.utc)
else:
    tz = zoneinfo.ZoneInfo(os.environ.get("TZ", "UTC"))
    dt = dt.replace(tzinfo=tz)
print(int(dt.timestamp()))
PY
    exit 0
fi
exec /bin/date "$@"
EOF
cat > "${DST_BIN}/flock" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
if ! du -sb / >/dev/null 2>&1; then
cat > "${DST_BIN}/du" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "-sb" ]]; then
    shift
    python3 - "$@" <<'PY'
import os, sys
for root in sys.argv[1:]:
    total = 0
    for dirpath, _, files in os.walk(root):
        for f in files:
            p = os.path.join(dirpath, f)
            if os.path.isfile(p):
                total += os.path.getsize(p)
    print(f"{total}\t{root}")
PY
    exit 0
fi
exec /usr/bin/du "$@"
EOF
chmod 755 "${DST_BIN}/du"
fi
if ! find "${WORK}" -maxdepth 1 -regextype posix-extended -regex '.*' -printf '%f\n' >/dev/null 2>&1; then
cat > "${DST_BIN}/find" <<'EOF'
#!/usr/bin/env bash
if [[ "$*" == *"-regextype posix-extended"* && "$*" == *"-printf %f\\n"* ]]; then
    dir="$1"
    python3 - "$dir" <<'PY'
import os, re, sys
pat = re.compile(r"^daily-[0-9]{8}-[0-9]{6}\.tar\.zst(\.gpg)?$")
for name in os.listdir(sys.argv[1]):
    p = os.path.join(sys.argv[1], name)
    if os.path.isfile(p) and pat.match(name):
        print(name)
PY
    exit 0
fi
exec /usr/bin/find "$@"
EOF
chmod 755 "${DST_BIN}/find"
fi
chmod 755 "${DST_BIN}/date" "${DST_BIN}/flock"

DST_RECV="${WORK}/dst-recv"
mkdir -p "${DST_RECV}/daily" "${DST_RECV}/weekly"
DST_CONF="${WORK}/dst-recv.conf"
cat > "${DST_CONF}" <<EOF
DIR="${DST_RECV}"
MIN_FREE_GB=1
MAX_TOTAL_GB=8
WEEKLY_EVERY_DAYS=6
EOF
printf 'old-weekly\n' > "${DST_RECV}/weekly/daily-20260306-033000.tar.zst"
UPLOAD_FILE="${WORK}/daily-20260312-033000.tar.zst"
printf 'new-daily-payload\n' > "${UPLOAD_FILE}"
UPLOAD_SIZE=$(PATH="${SHIM_BIN}:${PATH}" stat -c %s "${UPLOAD_FILE}")
UPLOAD_SHA=$(sha256_of "${UPLOAD_FILE}")
dst_out=""
if ! dst_out=$(TZ=America/Los_Angeles PATH="${DST_BIN}:${LARGE_DF_BIN}:${SHIM_BIN}:${PATH}" \
    MC_OFFSITE_RECV_CONF="${DST_CONF}" \
    "${RECV}" put "daily-20260312-033000.tar.zst" "${UPLOAD_SIZE}" "${UPLOAD_SHA}" < "${UPLOAD_FILE}" 2>&1); then
    fail "mc-offsite-recv put failed during DST check: ${dst_out}"
fi
grep -Fq "weekly daily-20260312-033000.tar.zst" <<<"${dst_out}" \
    || fail "mc-offsite-recv skipped weekly promotion across DST spring-forward: ${dst_out}"
[[ -f "${DST_RECV}/weekly/daily-20260312-033000.tar.zst" ]] \
    || fail "weekly hardlink missing after DST spring-forward promotion"

# Also verify mc-offsite (r2 target) promotes weekly across DST spring-forward.
OFFSITE="${ROOT_DIR}/ops/offsite/bin/mc-offsite"
DST_HOME="${WORK}/dst-home"
DST_BACKUPS="${WORK}/dst-backups"
DST_REMOTE="${WORK}/dst-r2"
mkdir -p "${DST_HOME}/.config/mc-offsite" "${DST_BACKUPS}" "${DST_REMOTE}/daily" "${DST_REMOTE}/weekly"
printf 'old-weekly\n' > "${DST_REMOTE}/weekly/daily-20260306-033000.tar.zst"
cp "${UPLOAD_FILE}" "${DST_BACKUPS}/daily-20260312-033000.tar.zst"
if ! stat -c %Y / >/dev/null 2>&1; then
cat > "${DST_BIN}/stat" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "-c" ]]; then
    case "${2:-}" in
        %s) exec /usr/bin/stat -f %z "$3" ;;
        %Y) exec /usr/bin/stat -f %m "$3" ;;
        %a) exec /usr/bin/stat -f %OLp "$3" ;;
    esac
fi
exec /usr/bin/stat "$@"
EOF
chmod 755 "${DST_BIN}/stat"
fi
cat > "${DST_BIN}/numfmt" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "${@: -1}"
EOF
cat > "${DST_BIN}/rclone" <<'EOF'
#!/usr/bin/env bash
while [[ "${1:-}" == --* ]]; do
    case "$1" in
        --retries|--low-level-retries|--s3-chunk-size|--s3-upload-concurrency|--bwlimit) shift 2 ;;
        *) shift ;;
    esac
done
cmd="$1"; shift
case "$cmd" in
    size) printf '{"count":1,"bytes":100}\n' ;;
    copyto)
        src="$1"; dst="$2"
        mkdir -p "$(dirname "$dst")"
        cp "$src" "$dst"
        ;;
    lsjson)
        p="$1"
        sz=$(stat -c %s "$p" 2>/dev/null || /usr/bin/stat -f %z "$p")
        printf '[{"Size":%s}]\n' "$sz"
        ;;
    lsf) ls -1 "$1" 2>/dev/null || true ;;
    deletefile) rm -f "$1" ;;
    cat) cat "$1" ;;
esac
EOF
chmod 755 "${DST_BIN}/numfmt" "${DST_BIN}/rclone"
offsite_out=""
if ! offsite_out=$(HOME="${DST_HOME}" TZ=America/Los_Angeles \
    MC_BACKUP_DIR="${DST_BACKUPS}" MC_LOCK="${WORK}/dst.lock" \
    OFFSITE_TARGET=r2 OFFSITE_RCLONE_REMOTE="${DST_REMOTE}" OFFSITE_MAX_AGE_H=999999 \
    PATH="${DST_BIN}:${SHIM_BIN}:${PATH}" \
    bash "${OFFSITE}" 2>&1); then
    fail "mc-offsite r2 failed during DST check: ${offsite_out}"
fi
grep -Fq "weekly copy weekly/daily-20260312-033000.tar.zst" <<<"${offsite_out}" \
    || fail "mc-offsite skipped weekly promotion across DST spring-forward: ${offsite_out}"
[[ -f "${DST_REMOTE}/weekly/daily-20260312-033000.tar.zst" ]] \
    || fail "mc-offsite weekly copy missing after DST spring-forward promotion"

# Also verify mc-offsite (r2 target) fails closed when the archive upload fails,
# even if a remote file of the same name and byte size already exists, and does
# not upload a .sha256 sidecar for the failed upload.
FAIL_HOME="${WORK}/fail-home"
FAIL_REMOTE="${WORK}/fail-r2"
FAIL_BIN="${WORK}/fail-bin"
mkdir -p "${FAIL_HOME}/.config/mc-offsite" "${FAIL_REMOTE}/daily" "${FAIL_REMOTE}/weekly" "${FAIL_BIN}"
cp "${UPLOAD_FILE}" "${FAIL_REMOTE}/daily/daily-20260312-033000.tar.zst"
cat > "${FAIL_BIN}/rclone" <<'EOF'
#!/usr/bin/env bash
while [[ "${1:-}" == --* ]]; do
    case "$1" in
        --retries|--low-level-retries|--s3-chunk-size|--s3-upload-concurrency|--bwlimit) shift 2 ;;
        *) shift ;;
    esac
done
cmd="$1"; shift
case "$cmd" in
    size) printf '{"count":1,"bytes":100}\n' ;;
    copyto)
        src="$1"; dst="$2"
        if [[ "$dst" == */daily/daily-20260312-033000.tar.zst ]]; then
            echo "simulated r2 upload error" >&2
            exit 1
        fi
        mkdir -p "$(dirname "$dst")"
        cp "$src" "$dst"
        ;;
    lsjson)
        p="$1"
        sz=$(stat -c %s "$p" 2>/dev/null || /usr/bin/stat -f %z "$p")
        printf '[{"Size":%s}]\n' "$sz"
        ;;
    lsf) ls -1 "$1" 2>/dev/null || true ;;
    deletefile) rm -f "$1" ;;
    cat) cat "$1" ;;
esac
EOF
chmod 755 "${FAIL_BIN}/rclone"
if fail_out=$(HOME="${FAIL_HOME}" TZ=America/Los_Angeles \
    MC_BACKUP_DIR="${DST_BACKUPS}" MC_LOCK="${WORK}/fail.lock" \
    OFFSITE_TARGET=r2 OFFSITE_RCLONE_REMOTE="${FAIL_REMOTE}" OFFSITE_MAX_AGE_H=999999 \
    PATH="${FAIL_BIN}:${DST_BIN}:${SHIM_BIN}:${PATH}" \
    bash "${OFFSITE}" 2>&1); then
    fail "mc-offsite r2 unexpectedly succeeded when archive upload failed: ${fail_out}"
fi
grep -Fq "upload failed for daily/daily-20260312-033000.tar.zst" <<<"${fail_out}" \
    || fail "expected upload failed error, got: ${fail_out}"
[[ ! -e "${FAIL_REMOTE}/daily/daily-20260312-033000.tar.zst.sha256" ]] \
    || fail "mc-offsite uploaded .sha256 sidecar after failed archive upload"
grep -Fq "FAIL r2 " "${FAIL_HOME}/.local/state/mc-offsite/last" \
    || fail "expected FAIL r2 status in state file"

# Also verify mc-offsite (r2 target) updates state file to FAIL r2 instead of
# leaving a stale OK when subsequent rclone steps fail (e.g. .sha256 upload or
# bucket size check).
STALE_HOME="${WORK}/stale-home"
STALE_REMOTE="${WORK}/stale-r2"
STALE_BIN="${WORK}/stale-bin"
mkdir -p "${STALE_HOME}/.local/state/mc-offsite" "${STALE_HOME}/.config/mc-offsite" \
    "${STALE_REMOTE}/daily" "${STALE_REMOTE}/weekly" "${STALE_BIN}"
cat > "${STALE_BIN}/rclone" <<'EOF'
#!/usr/bin/env bash
while [[ "${1:-}" == --* ]]; do
    case "$1" in
        --retries|--low-level-retries|--s3-chunk-size|--s3-upload-concurrency|--bwlimit) shift 2 ;;
        *) shift ;;
    esac
done
cmd="$1"; shift
case "$cmd" in
    size)
        if [[ "${FAKE_FAIL_STEP:-}" == "size" ]]; then
            echo "simulated size error" >&2
            exit 1
        fi
        printf '{"count":1,"bytes":100}\n'
        ;;
    copyto)
        src="$1"; dst="$2"
        if [[ "${FAKE_FAIL_STEP:-}" == "sha256" && "$dst" == *.sha256 ]]; then
            echo "simulated sha256 upload error" >&2
            exit 1
        fi
        mkdir -p "$(dirname "$dst")"
        cp "$src" "$dst"
        ;;
    lsjson)
        p="$1"
        sz=$(stat -c %s "$p" 2>/dev/null || /usr/bin/stat -f %z "$p")
        printf '[{"Size":%s}]\n' "$sz"
        ;;
    lsf)
        if [[ "${FAKE_FAIL_STEP:-}" == "prune_lsf" && "$1" == */daily/ ]]; then
            echo "simulated lsf error" >&2
            exit 1
        fi
        ls -1 "$1" 2>/dev/null || true
        ;;
    deletefile) rm -f "$1" ;;
    cat) cat "$1" ;;
esac
EOF
chmod 755 "${STALE_BIN}/rclone"
for step in size sha256 prune_lsf; do
    echo "OK r2 previous-run" > "${STALE_HOME}/.local/state/mc-offsite/last"
    if stale_out=$(HOME="${STALE_HOME}" TZ=America/Los_Angeles FAKE_FAIL_STEP="${step}" \
        MC_BACKUP_DIR="${DST_BACKUPS}" MC_LOCK="${WORK}/stale.lock" \
        OFFSITE_TARGET=r2 OFFSITE_RCLONE_REMOTE="${STALE_REMOTE}" OFFSITE_MAX_AGE_H=999999 \
        PATH="${STALE_BIN}:${DST_BIN}:${SHIM_BIN}:${PATH}" \
        bash "${OFFSITE}" 2>&1); then
        fail "mc-offsite r2 unexpectedly succeeded when ${step} failed: ${stale_out}"
    fi
    grep -Fq "FAIL r2 " "${STALE_HOME}/.local/state/mc-offsite/last" \
        || fail "mc-offsite r2 left stale state after ${step} failure: $(cat "${STALE_HOME}/.local/state/mc-offsite/last")"
done

# 2e. WEEKLY_KEEP=0 must skip promoting a weekly copy (and still prune any
#     pre-existing weekly archive) in both mc-offsite-recv and mc-offsite (r2).
WK0_RECV="${WORK}/wk0-recv"
mkdir -p "${WK0_RECV}/daily" "${WK0_RECV}/weekly"
printf 'old-weekly\n' > "${WK0_RECV}/weekly/daily-20260301-033000.tar.zst"
printf 'deadbeef  daily-20260301-033000.tar.zst\n' > "${WK0_RECV}/weekly/daily-20260301-033000.tar.zst.sha256"
WK0_CONF="${WORK}/wk0-recv.conf"
cat > "${WK0_CONF}" <<EOF
DIR="${WK0_RECV}"
MIN_FREE_GB=1
MAX_TOTAL_GB=8
WEEKLY_KEEP=0
EOF
wk0_recv_out=""
if ! wk0_recv_out=$(TZ=America/Los_Angeles PATH="${DST_BIN}:${LARGE_DF_BIN}:${SHIM_BIN}:${PATH}" \
    MC_OFFSITE_RECV_CONF="${WK0_CONF}" \
    "${RECV}" put "daily-20260312-033000.tar.zst" "${UPLOAD_SIZE}" "${UPLOAD_SHA}" < "${UPLOAD_FILE}" 2>&1); then
    fail "mc-offsite-recv put failed with WEEKLY_KEEP=0: ${wk0_recv_out}"
fi
if grep -Fq "weekly daily-20260312-033000.tar.zst" <<<"${wk0_recv_out}"; then
    fail "mc-offsite-recv promoted a weekly copy when WEEKLY_KEEP=0: ${wk0_recv_out}"
fi
[[ ! -e "${WK0_RECV}/weekly/daily-20260301-033000.tar.zst" ]] \
    || fail "mc-offsite-recv did not prune old weekly archive when WEEKLY_KEEP=0"
[[ ! -e "${WK0_RECV}/weekly/daily-20260312-033000.tar.zst" ]] \
    || fail "mc-offsite-recv left new weekly archive when WEEKLY_KEEP=0"

WK0_HOME="${WORK}/wk0-home"
WK0_REMOTE="${WORK}/wk0-r2"
WK0_LOG="${WORK}/wk0-rclone.log"
WK0_BIN="${WORK}/wk0-bin"
mkdir -p "${WK0_HOME}/.config/mc-offsite" "${WK0_REMOTE}/daily" "${WK0_REMOTE}/weekly" "${WK0_BIN}"
printf 'old-weekly\n' > "${WK0_REMOTE}/weekly/daily-20260301-033000.tar.zst"
cat > "${WK0_BIN}/rclone" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "${FAKE_RCLONE_LOG:?}"
while [[ "${1:-}" == --* ]]; do
    case "$1" in
        --retries|--low-level-retries|--s3-chunk-size|--s3-upload-concurrency|--bwlimit) shift 2 ;;
        *) shift ;;
    esac
done
cmd="$1"; shift
case "$cmd" in
    size) printf '{"count":1,"bytes":100}\n' ;;
    copyto)
        src="$1"; dst="$2"
        mkdir -p "$(dirname "$dst")"
        cp "$src" "$dst"
        ;;
    lsjson)
        p="$1"
        sz=$(stat -c %s "$p" 2>/dev/null || /usr/bin/stat -f %z "$p")
        printf '[{"Size":%s}]\n' "$sz"
        ;;
    lsf) ls -1 "$1" 2>/dev/null || true ;;
    deletefile) rm -f "$1" ;;
    cat) cat "$1" ;;
esac
EOF
chmod 755 "${WK0_BIN}/rclone"
: > "${WK0_LOG}"
wk0_offsite_out=""
if ! wk0_offsite_out=$(HOME="${WK0_HOME}" TZ=America/Los_Angeles \
    FAKE_RCLONE_LOG="${WK0_LOG}" \
    MC_BACKUP_DIR="${DST_BACKUPS}" MC_LOCK="${WORK}/wk0.lock" \
    OFFSITE_TARGET=r2 OFFSITE_RCLONE_REMOTE="${WK0_REMOTE}" OFFSITE_MAX_AGE_H=999999 \
    OFFSITE_WEEKLY_KEEP=0 \
    PATH="${WK0_BIN}:${DST_BIN}:${SHIM_BIN}:${PATH}" \
    bash "${OFFSITE}" 2>&1); then
    fail "mc-offsite r2 failed with OFFSITE_WEEKLY_KEEP=0: ${wk0_offsite_out}"
fi
if grep -Fq "weekly copy " <<<"${wk0_offsite_out}"; then
    fail "mc-offsite promoted a weekly copy when OFFSITE_WEEKLY_KEEP=0: ${wk0_offsite_out}"
fi
if grep -Fq "copyto " "${WK0_LOG}" && grep -Fq "/weekly/" "${WK0_LOG}" && grep -qE "copyto .*${WK0_REMOTE}/weekly/" "${WK0_LOG}"; then
    fail "mc-offsite invoked rclone copyto into weekly/ when OFFSITE_WEEKLY_KEEP=0: $(cat "${WK0_LOG}")"
fi
[[ ! -e "${WK0_REMOTE}/weekly/daily-20260301-033000.tar.zst" ]] \
    || fail "mc-offsite did not prune old weekly archive when OFFSITE_WEEKLY_KEEP=0"
[[ ! -e "${WK0_REMOTE}/weekly/daily-20260312-033000.tar.zst" ]] \
    || fail "mc-offsite left new weekly archive when OFFSITE_WEEKLY_KEEP=0"

# 3. ShellCheck must pass cleanly (including SC2337 pipefail/grep -q checks) on
#    the fixed ops scripts.
if command -v shellcheck >/dev/null 2>&1; then
    shellcheck -s bash \
        "${RECV}" \
        "${ROOT_DIR}/ops/harden-extra.sh" \
        "${BASH_SOURCE[0]}"
fi

echo "offsite-recv-verify checks passed"
