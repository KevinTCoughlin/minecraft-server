#!/usr/bin/env bash
# Property test for mc-backup. Each case fills a backup dir with archives of
# several tags and ages, runs mc-backup once with a random tag, retention and
# server state, and checks the result against a model:
#   - retention counts only the run's own archives, <tag>-YYYYmmdd-HHMMSS.tar.zst,
#     and keeps the newest MC_BACKUP_KEEP of them, the new one included;
#   - after that, every pre-YYYYmmdd-HHMMSS.tar.zst and
#     pre-<tag>-YYYYmmdd-HHMMSS.tar.zst archive is capped to the
#     newest MC_BACKUP_PRE_KEEP overall (default 3), newest mtime first;
#     MC_BACKUP_PRE_KEEP=0 skips that cap; daily-* and other non-pre-* names
#     are left alone;
#   - every other file in the dir is left alone;
#   - the new archive reads back, is mode 600, holds level.dat, and leaves out
#     caches and logs;
#   - an archive without level.dat fails the run and leaves no file behind;
#   - an MC_BACKUP_KEEP that is not a whole number of at least 1 is refused
#     before the server or the backup dir is touched;
#   - an MC_BACKUP_PRE_KEEP that is not a whole number of at least 0 is refused
#     the same way;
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

mtime_of() {
    stat -c %Y "$1" 2>/dev/null || stat -f %m "$1"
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

# check NAME TAG KEEP RUNNING LEVEL LOCK [PRE_KEEP]
# KEEP "-" leaves MC_BACKUP_KEEP unset. PRE_KEEP "-" leaves MC_BACKUP_PRE_KEEP
# unset. RUNNING, LEVEL and LOCK are 0 or 1.
check() {
    local name=$1 tag=$2 keep=$3 running=$4 level=$5 lock=$6 pre_keep=${7:--}
    local -a env_args=(
        HOME="${CASE}/home" PATH="${CASE}/path:${PATH}" TMPDIR="${CASE}"
        MC_DATA="${CASE}/data" MC_BACKUP_DIR="${CASE}/backups" MC_BIN="${CASE}/bin"
        MC_LOCK="${CASE}/maintenance.lock" MC_UNIT=minecraft-test.service
        FAKE_CALLS="${CASE}/calls" FAKE_RUNNING="${CASE}/running"
    )
    local -a args=(--tag "$tag")
    [[ "$keep" == "-" ]] || env_args+=(MC_BACKUP_KEEP="$keep")
    [[ "$pre_keep" == "-" ]] || env_args+=(MC_BACKUP_PRE_KEEP="$pre_keep")
    ((lock)) || args+=(--no-lock)
    ((running)) && : > "${CASE}/running"
    ((level)) && printf 'nbt\n' > "${CASE}/data/world/level.dat"

    local before after rc=0 f
    local -A file_mtime=()
    before="$(dir_listing "${CASE}/backups")"
    while IFS= read -r f; do
        [[ -n "$f" ]] || continue
        file_mtime[$f]=$(mtime_of "${CASE}/backups/${f}")
    done <<<"$before"
    env -i "${env_args[@]}" "$BASH" "$SCRIPT" "${args[@]}" > "${CASE}/out" 2>&1 || rc=$?
    after="$(dir_listing "${CASE}/backups")"
    local why="${name}: tag=${tag} keep=${keep} pre_keep=${pre_keep} running=${running} level=${level} lock=${lock}"

    if [[ "$keep" != "-" && ! "$keep" =~ ^[1-9][0-9]*$ ]]; then
        ((rc == 2)) || fail "${why}: exit ${rc}, want 2 for a bad MC_BACKUP_KEEP"
        [[ "$after" == "$before" ]] || fail "${why}: a refused run changed the backup dir"
        [[ ! -s "${CASE}/calls" ]] || fail "${why}: a refused run talked to the server"
        return
    fi
    if [[ "$pre_keep" != "-" && ! "$pre_keep" =~ ^(0|[1-9][0-9]*)$ ]]; then
        ((rc == 2)) || fail "${why}: exit ${rc}, want 2 for a bad MC_BACKUP_PRE_KEEP"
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

    local re="^${tag}-[0-9]{8}-[0-9]{6}\\.tar\\.zst\$" created="" expected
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
    local pre_keep_n=${pre_keep/#-/3}
    expected="$(
        {
            printf '%s\n' "${others[@]+"${others[@]}"}" "$created"
            printf '%s\n' "${own[@]+"${own[@]}"}" | sort -r | awk -v n=$((keep_n - 1)) 'NR <= n'
        } | sed '/^$/d' | sort
    )"
    if ((pre_keep_n > 0)); then
        local pre_re='^pre-([a-z0-9-]*-)?[0-9]{8}-[0-9]{6}\.tar\.zst$'
        local -a drop_pre=()
        # Newest mtime first. Test archives set mtime from the same epoch as
        # the UTC stamp in the name; the archive this run wrote is newest.
        # mtimes were snapshotted before the run, because a correct prune
        # deletes the older pre-* files the model still has to rank.
        while IFS= read -r f; do
            [[ -n "$f" ]] || continue
            [[ "$f" =~ $pre_re ]] || continue
            if [[ "$f" == "$created" ]]; then
                printf '%s %s\n' "9999999999" "$f"
            else
                printf '%s %s\n' "${file_mtime[$f]}" "$f"
            fi
        done <<<"$expected" | sort -nr | awk '{ print $2 }' > "${CASE}/pre-order"
        local i=0
        while IFS= read -r f; do
            [[ -n "$f" ]] || continue
            i=$((i + 1))
            ((i <= pre_keep_n)) || drop_pre+=("$f")
        done < "${CASE}/pre-order"
        expected="$(
            {
                while IFS= read -r f; do
                    [[ -n "$f" ]] || continue
                    local drop=0 d
                    for d in "${drop_pre[@]+"${drop_pre[@]}"}"; do
                        [[ "$f" == "$d" ]] && drop=1 && break
                    done
                    ((drop)) || printf '%s\n' "$f"
                done <<<"$expected"
            } | sed '/^$/d' | sort
        )"
    fi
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

TAGS=(daily pre-update pre-swap pre-plugin pre daily-test update)
KEEPS=(- - 1 2 3 7 9 0 -1 x 1.5)
PRE_KEEPS=(- - 0 1 2 3 5 -1 x 1.5)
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
        $((RANDOM % 2)) $((RANDOM % 7 > 0)) $((HAVE_FLOCK && RANDOM % 2)) \
        "${PRE_KEEPS[RANDOM % ${#PRE_KEEPS[@]}]}"
}

# Regressions first. A tag that begins another tag's name used to prune that
# tag's archives via the per-prefix glob: `--tag pre` treated pre-update-* and
# pre-swap-* as its own. Per-prefix retention still counts only exact names;
# the global pre-* cap then keeps the newest MC_BACKUP_PRE_KEEP of the rest.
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

# daily-* archives are never touched by pre-* pruning, even when the dir
# holds more pre-* snapshots than MC_BACKUP_PRE_KEEP.
new_case daily-untouched
add_file "${CASE}/backups/daily-20250101-000000.tar.zst" 1735689600
add_file "${CASE}/backups/daily-20250102-000000.tar.zst" 1735776000
add_file "${CASE}/backups/daily-test-20250103-000000.tar.zst" 1735862400
add_file "${CASE}/backups/update-20250104-000000.tar.zst" 1735948800
for i in 1 2 3 4 5; do
    add_file "${CASE}/backups/pre-update-2025010${i}-000000.tar.zst" $((1735689600 + i * 86400))
done
check "daily untouched by pre cap" daily 7 0 1 0 3
[[ -e "${CASE}/backups/daily-20250101-000000.tar.zst" ]] \
    || fail "daily-untouched: pre-* pruning removed a daily archive"
[[ -e "${CASE}/backups/daily-20250102-000000.tar.zst" ]] \
    || fail "daily-untouched: pre-* pruning removed a daily archive"
[[ -e "${CASE}/backups/daily-test-20250103-000000.tar.zst" ]] \
    || fail "daily-untouched: pre-* pruning removed daily-test"
[[ -e "${CASE}/backups/update-20250104-000000.tar.zst" ]] \
    || fail "daily-untouched: pre-* pruning removed a non-pre archive"

# Mixed pre-* tags are capped to the newest MC_BACKUP_PRE_KEEP total even
# when mc-backup runs with the default daily prefix.
new_case mixed-pre
add_file "${CASE}/backups/pre-world--swap-20250101-000000.tar.zst" 1735689600
add_file "${CASE}/backups/daily-20250101-000000.tar.zst" 1735689600
add_file "${CASE}/backups/pre-update-20250102-000000.tar.zst" 1735776000
add_file "${CASE}/backups/pre-plugin-20250103-000000.tar.zst" 1735862400
add_file "${CASE}/backups/pre-swap-20250104-000000.tar.zst" 1735948800
add_file "${CASE}/backups/pre-update-20250105-000000.tar.zst" 1736035200
add_file "${CASE}/backups/pre-plugin-20250106-000000.tar.zst" 1736121600
check "mixed pre cap on daily" daily 7 0 1 0 3
pre_left=0
shopt -s nullglob
for f in "${CASE}/backups"/pre-*.tar.zst; do
    pre_left=$((pre_left + 1))
done
shopt -u nullglob
((pre_left == 3)) || fail "mixed-pre: kept ${pre_left} pre-* archives, want 3"
[[ -e "${CASE}/backups/pre-plugin-20250106-000000.tar.zst" ]] \
    || fail "mixed-pre: newest pre-plugin archive was pruned"
[[ -e "${CASE}/backups/pre-update-20250105-000000.tar.zst" ]] \
    || fail "mixed-pre: second-newest pre-update archive was pruned"
[[ -e "${CASE}/backups/pre-swap-20250104-000000.tar.zst" ]] \
    || fail "mixed-pre: third-newest pre-swap archive was pruned"
[[ ! -e "${CASE}/backups/pre-plugin-20250103-000000.tar.zst" ]] \
    || fail "mixed-pre: older pre-plugin archive survived the cap"
[[ ! -e "${CASE}/backups/pre-update-20250102-000000.tar.zst" ]] \
    || fail "mixed-pre: oldest pre-update archive survived the cap"
[[ -e "${CASE}/backups/daily-20250101-000000.tar.zst" ]] \
    || fail "mixed-pre: daily archive was pruned"

# Custom MC_BACKUP_PRE_KEEP values, including 0 (skip the cap).
new_case pre-keep-1
add_file "${CASE}/backups/pre-update-20250101-000000.tar.zst" 1735689600
add_file "${CASE}/backups/pre-swap-20250102-000000.tar.zst" 1735776000
add_file "${CASE}/backups/pre-plugin-20250103-000000.tar.zst" 1735862400
check "custom pre keep 1" daily 7 0 1 0 1
[[ -e "${CASE}/backups/pre-plugin-20250103-000000.tar.zst" ]] \
    || fail "pre-keep-1: newest pre-* archive was pruned"
[[ ! -e "${CASE}/backups/pre-swap-20250102-000000.tar.zst" ]] \
    || fail "pre-keep-1: extra pre-* archive survived"
[[ ! -e "${CASE}/backups/pre-update-20250101-000000.tar.zst" ]] \
    || fail "pre-keep-1: oldest pre-* archive survived"

new_case pre-keep-0
add_file "${CASE}/backups/pre-update-20250101-000000.tar.zst" 1735689600
add_file "${CASE}/backups/pre-swap-20250102-000000.tar.zst" 1735776000
add_file "${CASE}/backups/pre-plugin-20250103-000000.tar.zst" 1735862400
add_file "${CASE}/backups/pre-audit-20250104-000000.tar.zst" 1735948800
check "pre keep 0 skips cap" daily 7 0 1 0 0
[[ -e "${CASE}/backups/pre-update-20250101-000000.tar.zst" ]] \
    || fail "pre-keep-0: skip pruned a pre-update archive"
[[ -e "${CASE}/backups/pre-swap-20250102-000000.tar.zst" ]] \
    || fail "pre-keep-0: skip pruned a pre-swap archive"
[[ -e "${CASE}/backups/pre-plugin-20250103-000000.tar.zst" ]] \
    || fail "pre-keep-0: skip pruned a pre-plugin archive"
[[ -e "${CASE}/backups/pre-audit-20250104-000000.tar.zst" ]] \
    || fail "pre-keep-0: skip pruned a one-off pre-audit archive"

new_case pre-keep-bad
add_file "${CASE}/backups/pre-update-20250101-000000.tar.zst" 1735689600
check "bad pre keep" daily 7 0 1 0 -1
check "bad pre keep word" daily 7 0 1 0 x

# Missing value after --tag must exit 2 with usage instead of crashing on
# unbound $2 under set -u.
new_case missing-tag-arg
rc=0
env -i HOME="${CASE}/home" PATH="${CASE}/path:${PATH}" TMPDIR="${CASE}" \
    MC_DATA="${CASE}/data" MC_BACKUP_DIR="${CASE}/backups" MC_BIN="${CASE}/bin" \
    MC_LOCK="${CASE}/maintenance.lock" MC_UNIT=minecraft-test.service \
    "$BASH" "$SCRIPT" --tag > "${CASE}/out" 2>&1 || rc=$?
((rc == 2)) || fail "missing-tag-arg: exit ${rc}, want 2: $(cat "${CASE}/out")"
grep -Fq "usage:" "${CASE}/out" || fail "missing-tag-arg: expected usage error, got: $(cat "${CASE}/out")"

# Wildcards in MC_BACKUP_EXCLUDES must be passed literally to tar rather than
# undergoing pathname expansion against the caller's current working directory.
new_case excludes-glob
printf 'nbt\n' > "${CASE}/data/world/level.dat"
printf 'skip-me\n' > "${CASE}/data/world/scratch.tmp"
mkdir -p "${CASE}/cwd"
printf 'decoy\n' > "${CASE}/cwd/decoy.tmp"
rc=0
(
    cd "${CASE}/cwd"
    env -i HOME="${CASE}/home" PATH="${CASE}/path:${PATH}" TMPDIR="${CASE}" \
        MC_DATA="${CASE}/data" MC_BACKUP_DIR="${CASE}/backups" MC_BIN="${CASE}/bin" \
        MC_LOCK="${CASE}/maintenance.lock" MC_UNIT=minecraft-test.service \
        MC_BACKUP_EXCLUDES='*.tmp' \
        "$BASH" "$SCRIPT" --tag daily --no-lock > "${CASE}/out" 2>&1
) || rc=$?
((rc == 0)) || fail "excludes-glob: exit ${rc}: $(cat "${CASE}/out")"
excl_archive="$(find "${CASE}/backups" -maxdepth 1 -name 'daily-*.tar.zst' | head -n 1)"
[[ -n "$excl_archive" ]] || fail "excludes-glob: no archive created"
excl_listing="$(tar --zstd -tf "$excl_archive")"
if grep -Fq 'scratch.tmp' <<<"$excl_listing"; then
    fail "excludes-glob: MC_BACKUP_EXCLUDES='*.tmp' expanded against cwd and failed to exclude scratch.tmp"
fi

seed=${BACKUP_SEED:-1}
cases=${BACKUP_CASES:-60}
for ((s = seed; s < seed + cases; s++)); do
    random_case "$s"
done

echo "Backup checks passed (10 regressions, ${cases} random cases from seed ${seed})"
