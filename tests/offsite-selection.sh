#!/usr/bin/env bash
# Regression test for mc-offsite archive selection and OFFSITE_WEEKLY_KEEP=0.
# Runs on both macOS and Linux using lightweight GNU-compatible shims where needed.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OFFSITE="${ROOT_DIR}/ops/offsite/bin/mc-offsite"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

fail() {
    echo "offsite-selection: $*" >&2
    exit 1
}

if ((BASH_VERSINFO[0] < 4)); then
    echo "offsite-selection: bash 4+ required; skipping"
    exit 0
fi

SHIM_BIN="${WORK}/bin"
mkdir -p "${SHIM_BIN}"

# Portable shims so mc-offsite's upload path runs deterministically on macOS too.
if ! stat -c %Y / >/dev/null 2>&1; then
    cat > "${SHIM_BIN}/stat" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "-c" && "${2:-}" == "%Y" ]]; then
    exec /usr/bin/stat -f %m "$3"
fi
if [[ "${1:-}" == "-c" && "${2:-}" == "%s" ]]; then
    exec /usr/bin/stat -f %z "$3"
fi
if [[ "${1:-}" == "-c" && "${2:-}" == "%a" ]]; then
    exec /usr/bin/stat -f %OLp "$3"
fi
exec /usr/bin/stat "$@"
EOF
    chmod 755 "${SHIM_BIN}/stat"
fi

if ! date -d 20200101 +%s >/dev/null 2>&1; then
    cat > "${SHIM_BIN}/date" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "-d" ]]; then
    shift
    spec="$1"
    shift
    if [[ "$spec" =~ ^[0-9]{8}$ ]]; then
        exec /bin/date -j -f "%Y%m%d" "$spec" "$@"
    fi
    echo "date: invalid date '${spec}'" >&2
    exit 1
fi
exec /bin/date "$@"
EOF
    chmod 755 "${SHIM_BIN}/date"
fi

if ! command -v flock >/dev/null 2>&1; then
    cat > "${SHIM_BIN}/flock" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
    chmod 755 "${SHIM_BIN}/flock"
fi

if ! command -v numfmt >/dev/null 2>&1; then
    cat > "${SHIM_BIN}/numfmt" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "${*: -1}"
EOF
    chmod 755 "${SHIM_BIN}/numfmt"
fi

if ! command -v sha256sum >/dev/null 2>&1; then
    cat > "${SHIM_BIN}/sha256sum" <<'EOF'
#!/usr/bin/env bash
exec shasum -a 256 "$@"
EOF
    chmod 755 "${SHIM_BIN}/sha256sum"
fi

# Fake rclone that records every copyto call and stores files in FAKE_R2_STORE.
cat > "${SHIM_BIN}/rclone" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
store="${FAKE_R2_STORE:?}"
remote="${FAKE_R2_REMOTE:?}"
rclone_log="${FAKE_R2_LOG:?}"
args=()
skip_next=0
for arg in "$@"; do
    if [[ "$skip_next" -eq 1 ]]; then
        skip_next=0
        continue
    fi
    case "$arg" in
        --retries|--low-level-retries|--s3-chunk-size|--s3-upload-concurrency|--bwlimit)
            skip_next=1
            ;;
        --stats-one-line|-v)
            ;;
        *)
            args+=("$arg")
            ;;
    esac
done
cmd="${args[0]:-}"
rel() {
    local p="$1"
    p="${p#"$remote"}"
    p="${p#/}"
    printf '%s\n' "$p"
}
case "$cmd" in
    size)
        printf '{"bytes":0,"count":0}\n'
        ;;
    lsf)
        dir="$(rel "${args[1]}")"
        if [[ -d "${store}/${dir}" ]]; then
            find "${store}/${dir}" -maxdepth 1 -type f -exec basename {} \;
        fi
        ;;
    lsjson)
        path="$(rel "${args[1]}")"
        if [[ ! -f "${store}/${path}" ]]; then
            printf '[]\n'
            exit 0
        fi
        printf '[{"Size":%s}]\n' "$(wc -c < "${store}/${path}" | tr -d ' ')"
        ;;
    copyto)
        src="${args[1]}"
        dest="$(rel "${args[2]}")"
        printf 'copyto %s\n' "$dest" >> "$rclone_log"
        mkdir -p "$(dirname "${store}/${dest}")"
        if [[ -f "$src" ]]; then
            cp "$src" "${store}/${dest}"
        else
            cp "${store}/$(rel "$src")" "${store}/${dest}"
        fi
        ;;
    deletefile)
        dest="$(rel "${args[1]}")"
        printf 'deletefile %s\n' "$dest" >> "$rclone_log"
        rm -f "${store}/${dest}"
        ;;
    *)
        printf 'fake rclone: unknown %s\n' "$cmd" >&2
        exit 1
        ;;
esac
EOF
chmod 755 "${SHIM_BIN}/rclone"

HOME_DIR="${WORK}/home"
BACKUPS="${WORK}/backups"
STORE="${WORK}/r2"
RCLONE_LOG="${WORK}/rclone.log"
mkdir -p "${HOME_DIR}" "${BACKUPS}" "${STORE}/daily" "${STORE}/weekly"

# Place a canonical daily backup and a NEWER non-canonical daily-test backup.
# mc-backup explicitly allows --tag daily-test alongside daily, so mc-offsite
# must ignore daily-test-* and upload only canonical daily-YYYYMMDD-HHMMSS.tar.zst.
TODAY="$(date +%Y%m%d)"
CANONICAL="daily-${TODAY}-120000.tar.zst"
CUSTOM="daily-test-${TODAY}-130000.tar.zst"
printf 'canonical-world\n' > "${BACKUPS}/${CANONICAL}"
printf 'custom-test-world\n' > "${BACKUPS}/${CUSTOM}"
now_epoch="$(date +%s)"
older_stamp="$(date -d "@$((now_epoch - 60))" '+%Y%m%d%H%M.%S' 2>/dev/null || date -r "$((now_epoch - 60))" '+%Y%m%d%H%M.%S')"
newer_stamp="$(date -d "@${now_epoch}" '+%Y%m%d%H%M.%S' 2>/dev/null || date -r "${now_epoch}" '+%Y%m%d%H%M.%S')"
touch -t "${older_stamp}" "${BACKUPS}/${CANONICAL}"
touch -t "${newer_stamp}" "${BACKUPS}/${CUSTOM}"

# Seed weekly/ with an existing canonical weekly backup so the R2 weekly date
# comparison path runs if weekly copying is enabled.
printf 'prev-weekly\n' > "${STORE}/weekly/daily-20200101-000000.tar.zst"

# 1. With OFFSITE_WEEKLY_KEEP=1, mc-offsite must select the canonical daily
#    archive (not daily-test-*) and upload it cleanly.
: > "${RCLONE_LOG}"
if ! out=$(PATH="${SHIM_BIN}:${PATH}" HOME="${HOME_DIR}" \
    MC_LOCK="${WORK}/maint.lock" MC_BACKUP_DIR="${BACKUPS}" \
    FAKE_R2_STORE="${STORE}" FAKE_R2_REMOTE="fake:bucket" FAKE_R2_LOG="${RCLONE_LOG}" \
    OFFSITE_TARGET=r2 OFFSITE_RCLONE_REMOTE="fake:bucket" \
    OFFSITE_DAILY_KEEP=2 OFFSITE_WEEKLY_KEEP=1 OFFSITE_MAX_GB=1 OFFSITE_MAX_AGE_H=36 \
    "$BASH" "${OFFSITE}" 2>&1); then
    fail "mc-offsite failed when daily-test-* was newer than canonical daily-*: ${out}"
fi
[[ -f "${STORE}/daily/${CANONICAL}" ]] \
    || fail "canonical daily archive was not uploaded: $(ls -la "${STORE}/daily")"
[[ ! -e "${STORE}/daily/${CUSTOM}" ]] \
    || fail "non-canonical daily-test-* archive was uploaded instead of canonical daily-*"

# 2. With OFFSITE_WEEKLY_KEEP=0, mc-offsite must NOT copy to weekly/ at all.
: > "${RCLONE_LOG}"
rm -rf "${STORE}/daily" "${STORE}/weekly"
mkdir -p "${STORE}/daily" "${STORE}/weekly"
if ! out=$(PATH="${SHIM_BIN}:${PATH}" HOME="${HOME_DIR}" \
    MC_LOCK="${WORK}/maint.lock" MC_BACKUP_DIR="${BACKUPS}" \
    FAKE_R2_STORE="${STORE}" FAKE_R2_REMOTE="fake:bucket" FAKE_R2_LOG="${RCLONE_LOG}" \
    OFFSITE_TARGET=r2 OFFSITE_RCLONE_REMOTE="fake:bucket" \
    OFFSITE_DAILY_KEEP=2 OFFSITE_WEEKLY_KEEP=0 OFFSITE_MAX_GB=1 OFFSITE_MAX_AGE_H=36 \
    "$BASH" "${OFFSITE}" 2>&1); then
    fail "mc-offsite failed with OFFSITE_WEEKLY_KEEP=0: ${out}"
fi
if grep -Fq 'copyto weekly/' "${RCLONE_LOG}"; then
    fail "mc-offsite copied to weekly/ even though OFFSITE_WEEKLY_KEEP=0: $(cat "${RCLONE_LOG}")"
fi

echo "offsite-selection checks passed"
