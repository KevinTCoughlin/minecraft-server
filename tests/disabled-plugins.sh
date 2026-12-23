#!/usr/bin/env bash
# DISABLED_PLUGINS skips baked jars, moves a previously copied copy aside,
# and does not follow a symlink at that path. A jar the image does not bundle
# stays. An unknown name is a warning and the entrypoint still exits 0.
# BUNDLED_PLUGINS=0 does not change the entrypoint: that switch only tells
# tests/paper-plugin-boot.sh to skip building RPEngine and RPE Paintball.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck disable=SC1091
source "$ROOT_DIR/scripts/disabled-plugins.sh"
ENTRYPOINT="${ROOT_DIR}/docker/entrypoint.sh"

fail() {
    echo "FAIL: $*" >&2
    exit 1
}

assert_match() {
    if ! plugin_token_matches "$1" "$2"; then
        fail "expected match: [$1] -> [$2]"
    fi
}

assert_nomatch() {
    if plugin_token_matches "$1" "$2"; then
        fail "unexpected match: [$1] -> [$2]"
    fi
}

assert_match blackjack blackjack-plugin-1.0.0.jar
assert_match BLACKJACK blackjack-plugin-1.0.0.jar
assert_match blackjack-plugin-1.0.0.jar blackjack-plugin-1.0.0.jar
assert_match blackjack-plugin-1.0.0 blackjack-plugin-1.0.0.jar
assert_match BlackjackPlugin blackjack-plugin-1.0.0.jar
assert_match fart fart-plugin-1.0.0.jar
assert_match FartPlugin fart-plugin-1.0.0.jar
assert_match example example-plugin-1.0.0.jar
assert_match ExamplePlugin example-plugin-1.0.0.jar
assert_match ArenaAnnouncer ArenaAnnouncer-1.0.0.jar
assert_match arena-announcer ArenaAnnouncer-1.0.0.jar
assert_match paintball-autojoin paintball-autojoin-plugin-1.0.0.jar
assert_match PaintballAutoJoin paintball-autojoin-plugin-1.0.0.jar
assert_match RPEngine RPEngine-0.3.6.jar
assert_match rpengine-0.3.6.jar RPEngine-0.3.6.jar
assert_match RPEngine RPEngine-0.3.8.jar
assert_match RPEngine rp-engine-0.3.8.jar
assert_match rp-engine-0.3.8.jar rp-engine-0.3.8.jar
assert_match RPE-paintball RPE-paintball-0.5.2.jar
assert_match RPEPaintball RPE-paintball-0.5.2.jar
assert_match rpe-paintball-0.5.2 RPE-paintball-0.5.2.jar
assert_match blackjack blackjack-plugin-1.0.0-1.jar
assert_match blackjack blackjack-plugin-1.0.0-rc-2.jar
assert_match RPE-paintball RPE-paintball-0.5.2-20261201.jar
assert_nomatch my my-2d-game.v1.jar
assert_nomatch DeathBanPro blackjack-plugin-1.0.0.jar
assert_nomatch fart blackjack-plugin-1.0.0.jar
assert_nomatch plugin blackjack-plugin-1.0.0.jar
assert_nomatch 1.0.0 blackjack-plugin-1.0.0.jar
assert_nomatch bj blackjack-plugin-1.0.0.jar
echo "ok names"

EP_PID=""
CASES=()

reset_flags() {
    rm -rf \
        /tmp/minecraft-console \
        /tmp/minecraft-server-ready \
        /tmp/minecraft-stop-requested \
        /tmp/minecraft-stop-once \
        /tmp/minecraft-stop-once.retry
}

cleanup() {
    if [[ -n "$EP_PID" ]]; then
        kill -KILL "$EP_PID" 2>/dev/null || true
        wait "$EP_PID" 2>/dev/null || true
        EP_PID=""
    fi
    local d
    if [[ ${#CASES[@]} -gt 0 ]]; then
        for d in "${CASES[@]}"; do
            rm -rf "$d"
        done
    fi
    reset_flags
}
trap cleanup EXIT

new_case() {
    CASE_DIR=$(mktemp -d "${TMPDIR:-/tmp}/disabled-plugins.XXXXXX")
    CASES+=("$CASE_DIR")
}

make_runtime() {
    local home="$1"
    mkdir -p "$home/bin" "$home/plugins"
    cat >"$home/jvm-opts.sh" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' '-Dmc.test=1'
EOF
    chmod 755 "$home/jvm-opts.sh"
    cat >"$home/bin/java" <<'EOF'
#!/usr/bin/env bash
mkdir -p logs
printf '%s\n' 'Done (0.1s)! For help, type "help"' >> logs/latest.log
exit 0
EOF
    chmod 755 "$home/bin/java"
    bash -n "$home/bin/java"
}

dump_case() {
    local work="$1"
    echo "--- stdout ---" >&2
    cat "$work/stdout" >&2 || true
    echo "--- stderr ---" >&2
    cat "$work/stderr" >&2 || true
}

# $1 home, $2 data, $3 work, $4 DISABLED_PLUGINS, $5 BUNDLED_PLUGINS
run_ep() {
    local home="$1"
    local data="$2"
    local work="$3"
    local disabled="$4"
    local bundled="$5"
    reset_flags
    PATH="${home}/bin:${PATH}" \
        MC_ENTRY_HOME="$home" \
        MC_ENTRY_DATA_DIR="$data" \
        DISABLED_PLUGINS="$disabled" \
        BUNDLED_PLUGINS="$bundled" \
        "$ENTRYPOINT" >"$work/stdout" 2>"$work/stderr" &
    EP_PID=$!
    local _ status=0
    for _ in $(seq 1 50); do
        if ! kill -0 "$EP_PID" 2>/dev/null; then
            break
        fi
        sleep 0.1
    done
    if kill -0 "$EP_PID" 2>/dev/null; then
        dump_case "$work"
        fail "entrypoint did not exit"
    fi
    wait "$EP_PID" || status=$?
    EP_PID=""
    if [[ "$status" -ne 0 ]]; then
        dump_case "$work"
        fail "entrypoint exited ${status}"
    fi
}

# Disabled jar is not copied. A previous copy is moved aside. An unknown
# name warns. A user-placed jar is left in place. An older jar of a baked
# plugin that is still enabled is removed, as before.
new_case
work="$CASE_DIR"
home="${work}/opt"
data="${work}/data"
make_runtime "$home"
mkdir -p "$data/plugins/RPEngine" "$data/plugins/.disabled"
printf 'new-blackjack\n' > "$home/plugins/blackjack-plugin-1.0.0.jar"
printf 'new-fart\n' > "$home/plugins/fart-plugin-1.0.0.jar"
printf 'new-example\n' > "$home/plugins/example-plugin-1.0.0.jar"
printf 'new-engine\n' > "$home/plugins/RPEngine-0.3.8.jar"
printf '%s\n' 'RPEngine-*.jar' 'rp-engine-*.jar' > "$home/plugins/.bundled-replace"
printf 'old-blackjack\n' > "$data/plugins/blackjack-plugin-1.0.0.jar"
printf 'old-engine\n' > "$data/plugins/RPEngine-0.2.3.jar"
printf 'old-release\n' > "$data/plugins/RPEngine-0.3.6.jar"
printf 'gradle-name\n' > "$data/plugins/rp-engine-0.3.8.jar"
printf 'old-current-engine\n' > "$data/plugins/RPEngine-0.3.8.jar"
printf 'deathban\n' > "$data/plugins/DeathBanPro-1.2.3.jar"
printf 'keep-config\n' > "$data/plugins/RPEngine/config.yml"
printf 'aside-sentinel\n' > "${work}/aside-sentinel"
ln -s "${work}/aside-sentinel" "$data/plugins/.disabled/fart-plugin-1.0.0.jar"
printf 'old-fart\n' > "$data/plugins/fart-plugin-1.0.0.jar"

run_ep "$home" "$data" "$work" $'blackjack, NotAPlugin, DeathBanPro\tfart' "0"

grep -F -q "Skipping bundled plugin blackjack-plugin-1.0.0.jar (DISABLED_PLUGINS)" "$work/stdout" \
    || { dump_case "$work"; fail "did not log skipping blackjack"; }
grep -F -q "Skipping bundled plugin fart-plugin-1.0.0.jar (DISABLED_PLUGINS)" "$work/stdout" \
    || { dump_case "$work"; fail "did not log skipping fart"; }
grep -F -q "Moved bundled plugin blackjack-plugin-1.0.0.jar aside to plugins/.disabled/blackjack-plugin-1.0.0.jar" "$work/stdout" \
    || { dump_case "$work"; fail "did not log moving blackjack aside"; }
grep -F -q "DISABLED_PLUGINS: no bundled plugin matches 'NotAPlugin'" "$work/stderr" \
    || { dump_case "$work"; fail "missing unknown-name warning"; }
grep -F -q "DISABLED_PLUGINS: no bundled plugin matches 'DeathBanPro'" "$work/stderr" \
    || { dump_case "$work"; fail "missing warning for a user-placed jar name"; }
if grep -F -q "no bundled plugin matches 'blackjack'" "$work/stderr" \
    || grep -F -q "no bundled plugin matches 'fart'" "$work/stderr"; then
    dump_case "$work"
    fail "a matched name was reported as unknown"
fi
[[ ! -e "$data/plugins/blackjack-plugin-1.0.0.jar" ]] || fail "disabled blackjack jar was left in plugins/"
[[ ! -e "$data/plugins/fart-plugin-1.0.0.jar" ]] || fail "disabled fart jar was left in plugins/"
[[ "$(cat "$data/plugins/.disabled/blackjack-plugin-1.0.0.jar")" == "old-blackjack" ]] \
    || fail "previous blackjack copy was not moved aside"
[[ "$(cat "$data/plugins/.disabled/fart-plugin-1.0.0.jar")" == "old-fart" ]] \
    || fail "previous fart copy was not moved aside"
[[ "$(cat "${work}/aside-sentinel")" == "aside-sentinel" ]] \
    || fail "moving fart followed a symlink in plugins/.disabled/"
[[ ! -L "$data/plugins/.disabled/fart-plugin-1.0.0.jar" ]] || fail "disabled fart jar is still a symlink"
[[ "$(cat "$data/plugins/example-plugin-1.0.0.jar")" == "new-example" ]] || fail "enabled example jar was not copied"
[[ "$(cat "$data/plugins/RPEngine-0.3.8.jar")" == "new-engine" ]] || fail "enabled RPEngine jar was not copied"
[[ ! -e "$data/plugins/RPEngine-0.2.3.jar" ]] || fail "old RPEngine jar was kept beside the baked jar"
[[ ! -e "$data/plugins/RPEngine-0.3.6.jar" ]] || fail "release RPEngine jar was kept beside the baked jar"
[[ ! -e "$data/plugins/rp-engine-0.3.8.jar" ]] || fail "Gradle-named RPEngine jar was kept beside the baked jar"
[[ "$(cat "$data/plugins/DeathBanPro-1.2.3.jar")" == "deathban" ]] || fail "user-placed jar was changed"
[[ "$(cat "$data/plugins/RPEngine/config.yml")" == "keep-config" ]] || fail "plugin config directory was changed"
[[ ! -e "$data/plugins/.bundled-replace" ]] || fail "replace manifest was copied onto the volume"

# Second start: the aside copy stays, and the baked jar is still not copied back.
run_ep "$home" "$data" "$work" "blackjack" ""
[[ ! -e "$data/plugins/blackjack-plugin-1.0.0.jar" ]] || fail "second start copied blackjack back"
[[ "$(cat "$data/plugins/.disabled/blackjack-plugin-1.0.0.jar")" == "old-blackjack" ]] \
    || fail "second start changed the aside copy"
[[ "$(cat "$data/plugins/fart-plugin-1.0.0.jar")" == "new-fart" ]] || fail "second start left fart disabled"
echo "ok skip, move aside, unknown name, user jar"

# Symlinks are unlinked. Their targets stay. Nothing is written in their place.
new_case
work="$CASE_DIR"
home="${work}/opt"
data="${work}/data"
make_runtime "$home"
mkdir -p "$data/plugins"
printf 'precious\n' > "${work}/sentinel"
printf 'new-blackjack\n' > "$home/plugins/blackjack-plugin-1.0.0.jar"
printf 'new-fart\n' > "$home/plugins/fart-plugin-1.0.0.jar"
printf 'new-example\n' > "$home/plugins/example-plugin-1.0.0.jar"
ln -s "${work}/sentinel" "$data/plugins/blackjack-plugin-1.0.0.jar"
ln -s /dev/null "$data/plugins/fart-plugin-1.0.0.jar"

run_ep "$home" "$data" "$work" "BlackjackPlugin, fart-plugin-1.0.0.jar" ""

[[ ! -e "$data/plugins/blackjack-plugin-1.0.0.jar" && ! -L "$data/plugins/blackjack-plugin-1.0.0.jar" ]] \
    || fail "blackjack symlink was not removed"
[[ ! -e "$data/plugins/fart-plugin-1.0.0.jar" && ! -L "$data/plugins/fart-plugin-1.0.0.jar" ]] \
    || fail "/dev/null symlink was not removed"
[[ ! -e "$data/plugins/.disabled/blackjack-plugin-1.0.0.jar" ]] || fail "symlink was moved aside instead of removed"
[[ ! -e "$data/plugins/.disabled/fart-plugin-1.0.0.jar" ]] || fail "/dev/null symlink was moved aside"
[[ "$(cat "${work}/sentinel")" == "precious" ]] || fail "disabled blackjack followed its symlink"
[[ -c /dev/null ]] || fail "/dev/null is gone"
[[ "$(cat "$data/plugins/example-plugin-1.0.0.jar")" == "new-example" ]] || fail "example was not copied"
grep -F -q "did not follow it" "$work/stdout" || { dump_case "$work"; fail "symlink removal was not logged"; }
echo "ok symlink and /dev/null"

# An enabled plugin replaces a symlink with the jar and does not write through it.
new_case
work="$CASE_DIR"
home="${work}/opt"
data="${work}/data"
make_runtime "$home"
mkdir -p "$data/plugins"
printf 'precious\n' > "${work}/sentinel"
printf 'new-blackjack\n' > "$home/plugins/blackjack-plugin-1.0.0.jar"
ln -s "${work}/sentinel" "$data/plugins/blackjack-plugin-1.0.0.jar"
run_ep "$home" "$data" "$work" "" "0"
[[ ! -L "$data/plugins/blackjack-plugin-1.0.0.jar" ]] || fail "enabled copy left the symlink in place"
[[ "$(cat "$data/plugins/blackjack-plugin-1.0.0.jar")" == "new-blackjack" ]] || fail "enabled copy did not install the jar"
[[ "$(cat "${work}/sentinel")" == "precious" ]] || fail "enabled copy followed the symlink"
[[ -c /dev/null ]] || fail "/dev/null is gone after an enabled copy"
echo "ok enabled copy does not follow a symlink"

# BUNDLED_PLUGINS=0 is the boot-test switch. The entrypoint still copies
# every baked jar unless DISABLED_PLUGINS names it.
new_case
work="$CASE_DIR"
home="${work}/opt"
data="${work}/data"
make_runtime "$home"
mkdir -p "$data/plugins"
printf 'new-blackjack\n' > "$home/plugins/blackjack-plugin-1.0.0.jar"
printf 'new-engine\n' > "$home/plugins/RPEngine-0.3.8.jar"
run_ep "$home" "$data" "$work" "" "0"
[[ "$(cat "$data/plugins/blackjack-plugin-1.0.0.jar")" == "new-blackjack" ]] \
    || fail "BUNDLED_PLUGINS=0 skipped a baked jar"
[[ "$(cat "$data/plugins/RPEngine-0.3.8.jar")" == "new-engine" ]] \
    || fail "BUNDLED_PLUGINS=0 skipped RPEngine"
run_ep "$home" "$data" "$work" "RPEngine" "0"
[[ ! -e "$data/plugins/RPEngine-0.3.8.jar" ]] || fail "DISABLED_PLUGINS did not skip RPEngine when BUNDLED_PLUGINS=0"
[[ "$(cat "$data/plugins/.disabled/RPEngine-0.3.8.jar")" == "new-engine" ]] \
    || fail "RPEngine was not moved aside when both variables were set"
[[ "$(cat "$data/plugins/blackjack-plugin-1.0.0.jar")" == "new-blackjack" ]] \
    || fail "BUNDLED_PLUGINS=0 plus DISABLED_PLUGINS changed an unnamed jar"
echo "ok BUNDLED_PLUGINS=0 still copies jars"

# A disabled baked plugin's older jar (the .bundled-replace glob) is moved
# aside, so Paper cannot load that copy either.
new_case
work="$CASE_DIR"
home="${work}/opt"
data="${work}/data"
make_runtime "$home"
mkdir -p "$data/plugins"
printf 'new-engine\n' > "$home/plugins/RPEngine-0.3.8.jar"
printf '%s\n' 'RPEngine-*.jar' 'RPEngine.jar' 'rp-engine-*.jar' > "$home/plugins/.bundled-replace"
printf 'old-engine\n' > "$data/plugins/RPEngine-0.2.3.jar"
printf 'hand-named\n' > "$data/plugins/RPEngine.jar"
printf 'old-release\n' > "$data/plugins/RPEngine-0.3.6.jar"
printf 'gradle-name\n' > "$data/plugins/rp-engine-0.3.8.jar"
printf 'old-current\n' > "$data/plugins/RPEngine-0.3.8.jar"
run_ep "$home" "$data" "$work" "rpengine" ""
[[ ! -e "$data/plugins/RPEngine-0.3.8.jar" ]] || fail "current RPEngine jar stayed in plugins/"
[[ ! -e "$data/plugins/RPEngine-0.3.6.jar" ]] || fail "release RPEngine jar stayed in plugins/"
[[ ! -e "$data/plugins/rp-engine-0.3.8.jar" ]] || fail "Gradle-named RPEngine jar stayed in plugins/"
[[ ! -e "$data/plugins/RPEngine-0.2.3.jar" ]] || fail "old RPEngine jar stayed in plugins/"
[[ ! -e "$data/plugins/RPEngine.jar" ]] || fail "RPEngine.jar stayed in plugins/"
[[ "$(cat "$data/plugins/.disabled/RPEngine-0.3.8.jar")" == "old-current" ]] || fail "current RPEngine was not the aside copy"
[[ "$(cat "$data/plugins/.disabled/RPEngine-0.3.6.jar")" == "old-release" ]] || fail "release RPEngine jar was deleted instead of moved aside"
[[ "$(cat "$data/plugins/.disabled/rp-engine-0.3.8.jar")" == "gradle-name" ]] || fail "Gradle-named RPEngine jar was deleted instead of moved aside"
[[ "$(cat "$data/plugins/.disabled/RPEngine-0.2.3.jar")" == "old-engine" ]] || fail "old RPEngine jar was deleted instead of moved aside"
[[ "$(cat "$data/plugins/.disabled/RPEngine.jar")" == "hand-named" ]] || fail "RPEngine.jar was not moved with the disabled plugin"
echo "ok disabled plugin moves older bundled jars aside"

# Bukkit name from plugin.yml, when the filename does not resemble it.
if command -v python3 >/dev/null 2>&1 && command -v unzip >/dev/null 2>&1; then
    new_case
    work="$CASE_DIR"
    home="${work}/opt"
    data="${work}/data"
    make_runtime "$home"
    mkdir -p "$data/plugins" "${work}/zip"
    printf 'name: WeirdName\nversion: 1.0.0\nmain: example.Main\n' > "${work}/zip/plugin.yml"
    python3 - "$home/plugins/oddball-9.9.9.jar" "${work}/zip/plugin.yml" <<'PY'
import sys, zipfile
with zipfile.ZipFile(sys.argv[1], "w") as jar:
    jar.write(sys.argv[2], "plugin.yml")
PY
    printf 'kept\n' > "$home/plugins/example-plugin-1.0.0.jar"
    run_ep "$home" "$data" "$work" "WeirdName" ""
    [[ ! -e "$data/plugins/oddball-9.9.9.jar" ]] || fail "plugin.yml name did not disable the jar"
    [[ "$(cat "$data/plugins/example-plugin-1.0.0.jar")" == "kept" ]] || fail "unrelated jar was skipped"
    if grep -F -q "no bundled plugin matches 'WeirdName'" "$work/stderr"; then
        dump_case "$work"
        fail "plugin.yml name was reported as unknown"
    fi
    # Quoted plugin.yml name with trailing whitespace and CRLF must still trim cleanly.
    printf 'name: "XY"   \r\nversion: 1.0.0\r\nmain: example.Main\r\n' > "${work}/zip/plugin.yml"
    python3 - "$home/plugins/short-quoted-1.0.0.jar" "${work}/zip/plugin.yml" <<'PY'
import sys, zipfile
with zipfile.ZipFile(sys.argv[1], "w") as jar:
    jar.write(sys.argv[2], "plugin.yml")
PY
    yml_name="$(bundled_plugin_yml_name "$home/plugins/short-quoted-1.0.0.jar")"
    [[ "$yml_name" == "XY" ]] || fail "expected trimmed plugin.yml name XY, got '${yml_name}'"
    if ! plugin_jar_matches_token "XY" "$home/plugins/short-quoted-1.0.0.jar"; then
        fail "quoted plugin.yml name with trailing whitespace did not match token XY"
    fi
    echo "ok plugin.yml name"
else
    echo "ok plugin.yml name (skipped: python3 or unzip missing)"
fi

# The image copies both files into /opt/minecraft. The repo entrypoint finds
# the helper under scripts/. This run uses the image layout.
new_case
work="$CASE_DIR"
home="${work}/opt"
data="${work}/data"
image="${work}/image"
mkdir -p "$image" "$data/plugins"
cp "$ENTRYPOINT" "$image/entrypoint.sh"
cp "$ROOT_DIR/scripts/disabled-plugins.sh" "$image/disabled-plugins.sh"
chmod 755 "$image/entrypoint.sh"
make_runtime "$home"
printf 'new-blackjack\n' > "$home/plugins/blackjack-plugin-1.0.0.jar"
printf 'old-blackjack\n' > "$data/plugins/blackjack-plugin-1.0.0.jar"
ENTRYPOINT="$image/entrypoint.sh" run_ep "$home" "$data" "$work" "blackjack" ""
[[ ! -e "$data/plugins/blackjack-plugin-1.0.0.jar" ]] || fail "image-layout entrypoint copied blackjack"
[[ "$(cat "$data/plugins/.disabled/blackjack-plugin-1.0.0.jar")" == "old-blackjack" ]] \
    || fail "image-layout entrypoint did not move blackjack aside"
echo "ok image layout"

echo "Disabled plugin tests passed"
