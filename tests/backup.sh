#!/usr/bin/env bash
# Property test for mc-backup. Each case fills a backup dir with archives of
# several tags and ages, runs mc-backup once with a random tag, retention and
# server state, and checks the result against a model:
#   - retention counts only the run's own archives, <tag>-YYYYmmdd-HHMMSS.tar.zst,
#     and keeps the newest MC_BACKUP_KEEP of them, the new one included;
#   - every other file in the dir is left alone;
#   - the new archive reads back, is mode 600, holds level.dat, and leaves out
#     caches and logs;
#   - an archive without level.dat fails the run and leaves no file behind;
#   - an MC_BACKUP_KEEP that is not a whole number of at least 1 is refused
#     before the server or the backup dir is touched;
#   - when the server runs, save-off is always followed by save-on.
# Fake mc-rcon, systemctl and logger stand in for the server. BACKUP_CASES sets
# the number of random cases (default 60), BACKUP_SEED the first seed.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCRIPT="${ROOT_DIR}/deploy/bin/mc-backup"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

fail() {
    echo "backup: $*" >&2
    exit 1
}

printf 'x\n' > "${WORK}/probe"
if ((BASH_VERSINFO[0] < 4)) || ! readlink -f "$SCRIPT" >/dev/null 2>&1 \
    || ! tar -C "$WORK" --zstd -cf "${WORK}/probe.tar.zst" probe >/dev/null 2>&1; then
    echo "Backup checks skipped (need bash 4+, readlink -f, and tar --zstd)"
    exit 0
fi

# Archive names are UTC; mtimes are set from the same epoch, so name order
# and mtime order agree.
utc_stamp() {
    local fmt=$2
    TZ=UTC date -d "@$1" "+${fmt}" 2>/dev/null || TZ=UTC date -r "$1" "+${fmt}"
}

add_file() {
    local path=$1 epoch=$2
    printf 'old\n' > "$path"
    TZ=UTC touch -t "$(utc_stamp "$epoch" '%Y%m%d%H%M.%S')" "$path"
}

dir_listing() (
    shopt -s nullglob dotglob
    cd "$1"
    for f in *; do printf '%s\n' "$f"; done | sort
)

new_case() {
    CASE="${WORK}/case-$1"
    mkdir -p "${CASE}/home" "${CASE}/backups" "${CASE}/bin" "${CASE}/path" \
        "${CASE}/data/world" "${CASE}/data/cache" "${CASE}/data/logs"
    printf 'level-name=world\n' > "${CASE}/data/server.properties"
    printf 'cache\n' > "${CASE}/data/cache/big.bin"
    printf 'log\n' > "${CASE}/data/logs/latest.log"
    cat > "${CASE}/bin/mc-rcon" <<'FAKE'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "${FAKE_CALLS:?}"
FAKE
    cat > "${CASE}/path/systemctl" <<'FAKE'
#!/usr/bin/env bash
[[ -f "${FAKE_RUNNING:?}" ]]
FAKE
    printf '#!/usr/bin/env bash\n' > "${CASE}/path/logger"
    chmod +x "${CASE}/bin/mc-rcon" "${CASE}/path/systemctl" "${CASE}/path/logger"
    : > "${CASE}/calls"
}

# check NAME TAG KEEP RUNNING LEVEL LOCK
# KEEP "-" leaves MC_BACKUP_KEEP unset. RUNNING, LEVEL and LOCK are 0 or 1.
check() {
    local name=$1 tag=$2 keep=$3 running=$4 level=$5 lock=$6
    local -a env_args=(
        HOME="${CASE}/home" PATH="${CASE}/path:${PATH}" TMPDIR="${CASE}"
        MC_DATA="${CASE}/data" MC_BACKUP_DIR="${CASE}/backups" MC_BIN="${CASE}/bin"
        MC_LOCK="${CASE}/maintenance.lock" MC_UNIT=minecraft-test.service
        FAKE_CALLS="${CASE}/calls" FAKE_RUNNING="${CASE}/running"
    )
    local -a args=(--tag "$tag")
    [[ "$keep" == "-" ]] || env_args+=(MC_BACKUP_KEEP="$keep")
    ((lock)) || args+=(--no-lock)
    ((running)) && : > "${CASE}/running"
    ((level)) && printf 'nbt\n' > "${CASE}/data/world/level.dat"

    local before after rc=0
    before="$(dir_listing "${CASE}/backups")"
    env -i "${env_args[@]}" "$BASH" "$SCRIPT" "${args[@]}" > "${CASE}/out" 2>&1 || rc=$?
    after="$(dir_listing "${CASE}/backups")"
    local why="${name}: tag=${tag} keep=${keep} running=${running} level=${level} lock=${lock}"

    if [[ "$keep" != "-" && ! "$keep" =~ ^[1-9][0-9]*$ ]]; then
        ((rc == 2)) || fail "${why}: exit ${rc}, want 2 for a bad MC_BACKUP_KEEP"
        [[ "$after" == "$before" ]] || fail "${why}: a refused run changed the backup dir"
        [[ ! -s "${CASE}/calls" ]] || fail "${why}: a refused run talked to the server"
        return
    fi
    if ((running)) && grep -qx 'save-off' "${CASE}/calls"; then
        [[ "$(tail -n 1 "${CASE}/calls")" == "save-on" ]] \
            || fail "${why}: save-off without a final save-on: $(tr '\n' ' ' < "${CASE}/calls")"
    fi
    if ! ((level)); then
        ((rc != 0)) || fail "${why}: an archive without level.dat passed"
        [[ "$after" == "$before" ]] \
            || fail "${why}: a failed backup changed the backup dir: $(comm -13 <(echo "$before") <(echo "$after") | tr '\n' ' ')"
        return
    fi
    ((rc == 0)) || fail "${why}: exit ${rc}: $(tail -n 3 "${CASE}/out")"

    local re="^${tag}-[0-9]{8}-[0-9]{6}\\.tar\\.zst\$" f created="" expected
    local -a own=() others=()
    while IFS= read -r f; do
        [[ -n "$f" ]] || continue
        if [[ "$f" =~ $re ]]; then own+=("$f"); else others+=("$f"); fi
    done <<<"$before"
    while IFS= read -r f; do
        [[ -n "$f" ]] || continue
        if ! grep -qxF -- "$f" <<<"$before"; then
            [[ -z "$created" ]] || fail "${why}: more than one new file: ${created} ${f}"
            created=$f
        fi
    done <<<"$after"
    [[ "$created" =~ $re ]] || fail "${why}: new file '${created}' is not a ${tag} archive"
    local keep_n=${keep/#-/7}
    expected="$(
        {
            printf '%s\n' "${others[@]+"${others[@]}"}" "$created"
            printf '%s\n' "${own[@]+"${own[@]}"}" | sort -r | awk -v n=$((keep_n - 1)) 'NR <= n'
        } | sed '/^$/d' | sort
    )"
    [[ "$after" == "$expected" ]] || fail "${why}: kept files differ from the model:
$(diff <(echo "$expected") <(echo "$after") || true)"

    local archive="${CASE}/backups/${created}" listing
    [[ -n "$(find "$archive" -perm 600)" ]] || fail "${why}: ${created} is not mode 600"
    listing="$(tar --zstd -tf "$archive")" || fail "${why}: ${created} does not read back"
    grep -qx './world/level.dat' <<<"$listing" || fail "${why}: ${created} has no level.dat"
    if grep -Eq '^\./(cache|logs)/' <<<"$listing"; then
        fail "${why}: ${created} holds caches or logs"
    fi
}

TAGS=(daily pre-update pre-swap pre daily-test update)
KEEPS=(- - 1 2 3 7 9 0 -1 x 1.5)
HAVE_FLOCK=0
command -v flock >/dev/null 2>&1 && HAVE_FLOCK=1

random_case() {
    local seed=$1 i n epoch name tag
    RANDOM=$seed
    new_case "$seed"
    n=$((RANDOM % 13))
    for ((i = 0; i < n; i++)); do
        tag=${TAGS[RANDOM % ${#TAGS[@]}]}
        # Some time in 2025, well before the run.
        epoch=$((1735689600 + (RANDOM * 32768 + RANDOM) % 31536000))
        name="${tag}-$(utc_stamp "$epoch" '%Y%m%d-%H%M%S').tar.zst"
        [[ -e "${CASE}/backups/${name}" ]] || add_file "${CASE}/backups/${name}" "$epoch"
    done
    ((RANDOM % 3)) || add_file "${CASE}/backups/daily-copy.tar.zst" 1735689600
    ((RANDOM % 3)) || add_file "${CASE}/backups/daily-20250101-000000.tar.zst.part" 1735689600
    ((RANDOM % 3)) || add_file "${CASE}/backups/notes.txt" 1735689600
    check "seed ${seed}" "${TAGS[RANDOM % ${#TAGS[@]}]}" "${KEEPS[RANDOM % ${#KEEPS[@]}]}" \
        $((RANDOM % 2)) $((RANDOM % 7 > 0)) $((HAVE_FLOCK && RANDOM % 2))
}

# Regressions first. A tag that begins another tag's name pruned that tag's
# archives: `--tag pre` kept the newest 7 of pre-*, pre-update-* and pre-swap-*.
new_case pre
for i in 1 2 3; do
    add_file "${CASE}/backups/pre-update-2025010${i}-000000.tar.zst" $((1735689600 + i * 86400))
done
check "pre-update kept" pre 1 0 1 0

# An archive without level.dat kept its name, so mc-offsite uploaded it as the
# newest daily and retention counted it.
new_case nolevel
check "no level.dat" daily - 1 0 0

# MC_BACKUP_KEEP=0 pruned the archive the run had just written.
new_case keep0
add_file "${CASE}/backups/daily-20250101-000000.tar.zst" 1735689600
check "keep 0" daily 0 0 1 0

seed=${BACKUP_SEED:-1}
cases=${BACKUP_CASES:-60}
for ((s = seed; s < seed + cases; s++)); do
    random_case "$s"
done

echo "Backup checks passed (3 regressions, ${cases} random cases from seed ${seed})"
