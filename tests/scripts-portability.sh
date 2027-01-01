#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORK_DIR="${ROOT_DIR}/.script-portability-test"
SERVER_DIR="${WORK_DIR}/server"
BACKUP_DIR="${WORK_DIR}/backups"

cleanup() {
    rm -rf "$WORK_DIR"
}
trap cleanup EXIT

rm -rf "$WORK_DIR"
mkdir -p "$SERVER_DIR/world" "$SERVER_DIR/parkour" "$BACKUP_DIR"
: > "$SERVER_DIR/world/level.dat"
: > "$SERVER_DIR/parkour/level.dat"
: > "$SERVER_DIR/world/data.txt"

for index in 1 2 3; do
    archive="${BACKUP_DIR}/minecraft-backup-20000101-00000${index}.tar.gz"
    tar -czf "$archive" -C "$SERVER_DIR" world
    sleep 1
done

SERVER_DIR="$SERVER_DIR" BACKUP_DIR="$BACKUP_DIR" MAX_BACKUPS=2 \
    "$ROOT_DIR/scripts/backup.sh"

backup_count=$(find "$BACKUP_DIR" -type f -name 'minecraft-backup-*.tar.gz' | wc -l | tr -d ' ')
[[ "$backup_count" == "2" ]]
# Test archives use controlled, whitespace-free names.
# shellcheck disable=SC2012
latest_backup=$(ls -1t "$BACKUP_DIR"/minecraft-backup-*.tar.gz | head -1)
archive_listing=$(tar -tzf "$latest_backup")
grep -q '^parkour/level.dat$' <<< "$archive_listing"
grep -q '^world/level.dat$' <<< "$archive_listing"

# Relative BACKUP_DIR and SERVER_DIR must resolve against the caller's cwd,
# not against SERVER_DIR after backup.sh changes into it.
REL_BACKUP_DIR="${WORK_DIR}/rel-backups"
mkdir -p "$REL_BACKUP_DIR"
tar -czf "${REL_BACKUP_DIR}/minecraft-backup-20000101-000001.tar.gz" -C "$SERVER_DIR" world
sleep 1
(
    cd "$WORK_DIR"
    SERVER_DIR="server" BACKUP_DIR="rel-backups" MAX_BACKUPS=1 \
        "$ROOT_DIR/scripts/backup.sh"
)
rel_backup_count=$(find "$REL_BACKUP_DIR" -type f -name 'minecraft-backup-*.tar.gz' | wc -l | tr -d ' ')
[[ "$rel_backup_count" == "1" ]]
[[ ! -e "${REL_BACKUP_DIR}/minecraft-backup-20000101-000001.tar.gz" ]]
[[ ! -e "${SERVER_DIR}/rel-backups" ]]

SERVER_DIR="$SERVER_DIR" "$ROOT_DIR/scripts/update-paper.sh" --help >/dev/null

if grep -Eq 'mapfile|find .*(-printf|-maxdepth|-mindepth)|sort -V' \
    "$ROOT_DIR/scripts/backup.sh" \
    "$ROOT_DIR/scripts/update-paper.sh" \
    "$ROOT_DIR/scripts/jvm-opts.sh" \
    "$ROOT_DIR/scripts/measure-compact-headers.sh"; then
    echo "GNU-only shell construct found" >&2
    exit 1
fi

grep -q 'command -v shasum' "$ROOT_DIR/scripts/update-paper.sh"

# 26.3 builds 271 and 272 regressed default disconnect leave messages.
# The selector must skip them and still accept 273 or newer. Other
# Minecraft versions do not use this deny list.
if ! command -v jq >/dev/null 2>&1; then
    echo "jq is required to test Paper build selection" >&2
    exit 1
fi
(
    # update-paper.sh reads this guard when sourced (SC2034 false positive).
    # shellcheck disable=SC2034
    UPDATE_PAPER_SOURCE_ONLY=1
    # shellcheck disable=SC1091
    source "$ROOT_DIR/scripts/update-paper.sh"
    denied=$(printf '%s\n' "${DENIED_PAPER_26_3_BUILDS[@]}" | jq -sc '.')
    [[ "$denied" == "$(jq -nc '[271,272]')" ]]

    stable_builds='[
        {"id":270,"channel":"STABLE","downloads":{"server:default":{"url":"a"}}},
        {"id":271,"channel":"STABLE","downloads":{"server:default":{"url":"b"}}},
        {"id":272,"channel":"STABLE","downloads":{"server:default":{"url":"c"}}},
        {"id":273,"channel":"STABLE","downloads":{"server:default":{"url":"d"}}},
        {"id":274,"channel":"STABLE","downloads":{"server:default":{"url":"e"}}}
    ]'
    got=$(select_paper_build "$denied" <<< "$stable_builds" | jq -r '.id')
    [[ "$got" == "274" ]]

    capped='[
        {"id":270,"channel":"STABLE","downloads":{"server:default":{"url":"a"}}},
        {"id":271,"channel":"STABLE","downloads":{"server:default":{"url":"b"}}},
        {"id":272,"channel":"STABLE","downloads":{"server:default":{"url":"c"}}}
    ]'
    got=$(select_paper_build "$denied" <<< "$capped" | jq -r '.id')
    [[ "$got" == "270" ]]

    # No stable build: nothing is selected unless unstable builds were asked
    # for. Then 271 is still refused and the newer allowed build is taken.
    unstable='[
        {"id":271,"channel":"ALPHA","downloads":{"server:default":{"url":"b"}}},
        {"id":273,"channel":"ALPHA","downloads":{"server:default":{"url":"d"}}}
    ]'
    got=$(select_paper_build "$denied" <<< "$unstable")
    [[ -z "$got" ]]
    got=$(select_paper_build "$denied" false <<< "$unstable")
    [[ -z "$got" ]]
    got=$(select_paper_build "$denied" true <<< "$unstable" | jq -r '.id')
    [[ "$got" == "273" ]]

    # A stable build wins over a newer unstable one, asked for or not.
    mixed='[
        {"id":10,"channel":"STABLE","downloads":{"server:default":{"url":"a"}}},
        {"id":11,"channel":"BETA","downloads":{"server:default":{"url":"b"}}}
    ]'
    got=$(select_paper_build '[]' <<< "$mixed" | jq -r '.id')
    [[ "$got" == "10" ]]
    got=$(select_paper_build '[]' true <<< "$mixed" | jq -r '.id')
    [[ "$got" == "10" ]]

    # Only 26.3 has a deny list.
    [[ "$(denied_builds_json 26.3)" == "[271,272]" ]]
    [[ "$(denied_builds_json 26.4)" == "[]" ]]

    # --latest walks release versions newest first, by number and not by
    # the order Paper lists them, and ignores -rc and -pre versions.
    project='{"versions":{
        "26.4":["26.4","26.4-rc-2"],
        "1.21":["1.21.11","1.21.9","1.21.10","1.21"],
        "26.3":["26.3","26.3-rc-3"]
    }}'
    got=$(release_versions_newest_first <<< "$project" | tr '\n' ' ')
    [[ "$got" == "26.4 26.3 1.21.11 1.21.10 1.21.9 1.21 " ]]

    # An empty deny list is what non-26.3 versions pass in.
    got=$(select_paper_build '[]' <<< "$capped" | jq -r '.id')
    [[ "$got" == "272" ]]
)

# update-paper.sh against a stubbed Fill API where the newest version, 26.4,
# has only ALPHA builds. The stub serves no jar, so every run stops at the
# download, after the version and build are chosen.
export FILL_DIR="${WORK_DIR}/fill"
UPDATE_DIR="${WORK_DIR}/update-server"
mkdir -p "$FILL_DIR/bin" "$UPDATE_DIR"
cat > "$FILL_DIR/project.json" << 'EOF'
{"versions":{"26.4":["26.4","26.4-rc-2"],"26.3":["26.3","26.3-rc-3"],"1.21":["1.21.11"]}}
EOF
cat > "$FILL_DIR/builds-26.4.json" << 'EOF'
[{"id":64,"channel":"ALPHA","downloads":{"server:default":{"name":"paper-26.4-64.jar","url":"https://fill.invalid/paper-26.4-64.jar","checksums":{"sha256":"00"}}}},
 {"id":62,"channel":"ALPHA","downloads":{"server:default":{"name":"paper-26.4-62.jar","url":"https://fill.invalid/paper-26.4-62.jar","checksums":{"sha256":"00"}}}}]
EOF
cat > "$FILL_DIR/builds-26.3.json" << 'EOF'
[{"id":273,"channel":"STABLE","downloads":{"server:default":{"name":"paper-26.3-273.jar","url":"https://fill.invalid/paper-26.3-273.jar","checksums":{"sha256":"00"}}}},
 {"id":272,"channel":"STABLE","downloads":{"server:default":{"name":"paper-26.3-272.jar","url":"https://fill.invalid/paper-26.3-272.jar","checksums":{"sha256":"00"}}}}]
EOF
cat > "$FILL_DIR/bin/curl" << 'EOF'
#!/usr/bin/env bash
# The URL is the last argument of every curl call in update-paper.sh.
url="${!#}"
case "$url" in
    */projects/paper) cat "$FILL_DIR/project.json" ;;
    */projects/paper/versions/26.4/builds) cat "$FILL_DIR/builds-26.4.json" ;;
    */projects/paper/versions/26.3/builds) cat "$FILL_DIR/builds-26.3.json" ;;
    *) exit 22 ;;
esac
EOF
chmod +x "$FILL_DIR/bin/curl"

# Run update-paper.sh against the stub. It must fail (no jar is served) and
# must not leave a jar behind.
update_paper_stubbed() {
    local out status=0
    out=$(PATH="$FILL_DIR/bin:$PATH" SERVER_DIR="$UPDATE_DIR" \
        "$ROOT_DIR/scripts/update-paper.sh" "$@" 2>&1) || status=$?
    if [[ "$status" -eq 0 || -e "$UPDATE_DIR/paper.jar" ]]; then
        echo "update-paper.sh $* should have stopped before installing a jar" >&2
        echo "$out" >&2
        exit 1
    fi
    printf '%s\n' "$out"
}

expect_output() {
    local out="$1" want="$2"
    if [[ "$out" != *"$want"* ]]; then
        echo "Expected update-paper.sh output to contain: $want" >&2
        echo "$out" >&2
        exit 1
    fi
}

reject_output() {
    local out="$1" unwanted="$2"
    if [[ "$out" == *"$unwanted"* ]]; then
        echo "update-paper.sh output must not contain: $unwanted" >&2
        echo "$out" >&2
        exit 1
    fi
}

# No option: stay on the tracked 26.3 line and its newest allowed STABLE build.
echo "26.3-270" > "$UPDATE_DIR/.paper-version"
out=$(update_paper_stubbed)
expect_output "$out" "Fetching PaperMC build for Minecraft 26.3"
expect_output "$out" "Latest build: 273"

# --latest skips the ALPHA-only 26.4 and lands on 26.3.
out=$(update_paper_stubbed --latest)
expect_output "$out" "Paper 26.4 has no STABLE build yet"
expect_output "$out" "Resolved 'latest' to 26.3"
expect_output "$out" "Latest build: 273"

# Naming 26.4 is not enough to take an ALPHA build.
out=$(update_paper_stubbed --version 26.4)
expect_output "$out" "Paper 26.4 has no STABLE build"
expect_output "$out" "--allow-unstable"
reject_output "$out" "Downloading"
out=$(MC_VERSION=26.4 update_paper_stubbed)
expect_output "$out" "--allow-unstable"
reject_output "$out" "Downloading"

# Asking for it takes the newest ALPHA build and says so.
for unstable_args in "--version 26.4 --allow-unstable" "--snapshot" "--latest --allow-unstable"; do
    # The arguments are split on purpose.
    # shellcheck disable=SC2086
    out=$(update_paper_stubbed $unstable_args)
    expect_output "$out" "Fetching PaperMC build for Minecraft 26.4"
    expect_output "$out" "Latest build: 64"
    expect_output "$out" "channel ALPHA, not STABLE"
    expect_output "$out" "Downloading paper-26.4-64.jar"
done
out=$(ALLOW_UNSTABLE=true update_paper_stubbed --version 26.4)
expect_output "$out" "Latest build: 64"
[[ "$(<"$UPDATE_DIR/.paper-version")" == "26.3-270" ]]

# Version matching must be literal, not regex or grep options.
for bad_ver in '26..' '.*' '-e'; do
    out=$(update_paper_stubbed --version "$bad_ver")
    expect_output "$out" "Version ${bad_ver} not found"
    reject_output "$out" "Finding latest build"
done

# Missing argument to --version must fail cleanly instead of unbound variable.
out=$(update_paper_stubbed --version)
expect_output "$out" "--version requires a value"
reject_output "$out" "unbound variable"

"$ROOT_DIR/tests/jvm-opts.sh"
"$ROOT_DIR/tests/compact-headers.sh"
"$ROOT_DIR/tests/start-script.sh"
"$ROOT_DIR/tests/setup-script.sh"
"$ROOT_DIR/tests/deploy-script.sh"
echo "Script portability checks passed"
