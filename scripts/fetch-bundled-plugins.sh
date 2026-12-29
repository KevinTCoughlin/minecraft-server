#!/usr/bin/env bash
# Build RPEngine and RPE Paintball from the pinned fork commits. Writes jars
# and .bundled-replace into --out.
#
#   scripts/fetch-bundled-plugins.sh --out build/bundled-plugins
#   scripts/fetch-bundled-plugins.sh --out /bundled --only engine
#   ENGINE_JAR=/engine/RPEngine-0.3.8.jar \
#     scripts/fetch-bundled-plugins.sh --out /bundled --only paintball
#
# The lock is docker/bundled-plugins.lock. RPEngine's Gradle 8.10.2 runs on
# JDK 21 (JAVA21_HOME when the current JVM is newer). The shadow jar is
# copied as RPEngine-<version>.jar. RPE Paintball's Gradle 9.9.4 runs on the
# current JDK and compiles against that jar. The script is what the image
# build and tests/paper-plugin-boot.sh both run.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck disable=SC1091 # helpers live beside this script and are shellchecked on their own
source "${ROOT_DIR}/scripts/bundled-plugins-lib.sh"
# shellcheck disable=SC1091
source "${ROOT_DIR}/scripts/gradle-retry.sh"

LOCK_FILE="${BUNDLED_PLUGINS_LOCK:-${ROOT_DIR}/docker/bundled-plugins.lock}"
OUT=""
ONLY="all"

usage() {
    sed -n '2,12p' "$0"
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --out)
            [[ $# -ge 2 ]] || { echo "--out needs a directory" >&2; exit 2; }
            OUT="$2"
            shift 2
            ;;
        --only)
            [[ $# -ge 2 ]] || { echo "--only needs engine, paintball, or all" >&2; exit 2; }
            ONLY="$2"
            shift 2
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            echo "unknown argument: $1" >&2
            exit 2
            ;;
    esac
done

if [[ -z "$OUT" ]]; then
    echo "Pass --out DIR" >&2
    exit 2
fi
case "$ONLY" in
    all|engine|paintball) ;;
    *)
        echo "--only must be engine, paintball, or all" >&2
        exit 2
        ;;
esac

command -v git >/dev/null 2>&1 || { echo "git is required" >&2; exit 1; }

sha256_of() {
    if command -v sha256sum >/dev/null 2>&1; then
        sha256sum "$1" | awk '{print $1}'
    elif command -v shasum >/dev/null 2>&1; then
        shasum -a 256 "$1" | awk '{print $1}'
    else
        echo "SHA-256 verification requires sha256sum or shasum" >&2
        exit 1
    fi
}

java_version_line() {
    local bin="$1"
    local output line
    output=$("$bin" -version 2>&1 || true)
    line=$(grep -Em1 '^[[:space:]]*(openjdk|java) version "' <<< "$output" || true)
    if [[ -n "$line" ]]; then
        printf '%s\n' "$line"
    else
        head -n 1 <<< "$output"
    fi
}

java_major() {
    local bin="$1"
    local line version_str major=""
    line=$(java_version_line "$bin")
    if [[ "$line" == *'version "'* ]]; then
        version_str="${line#*version \"}"
        version_str="${version_str%%\"*}"
        if [[ "$version_str" =~ ^1\.([0-9]+) ]]; then
            major="${BASH_REMATCH[1]}"
        elif [[ "$version_str" =~ ^([0-9]+) ]]; then
            major="${BASH_REMATCH[1]}"
        fi
    fi
    if [[ ! "$major" =~ ^[0-9]+$ ]]; then
        echo "Could not read a Java version from: ${line}" >&2
        exit 1
    fi
    printf '%s\n' "$((10#$major))"
}

java_home_of() {
    local bin="$1"
    local resolved
    if command -v realpath >/dev/null 2>&1; then
        resolved=$(realpath "$bin")
    else
        resolved=$(readlink -f "$bin")
    fi
    dirname "$(dirname "$resolved")"
}

# Gradle 8.10.2 runs on Java 21 through 23. The engine's compile toolchain
# is Java 21, so the launcher JDK has to be one of those.
engine_java_home() {
    local home bin major
    if [[ -n "${JAVA21_HOME:-}" && -x "${JAVA21_HOME}/bin/java" ]]; then
        printf '%s\n' "$JAVA21_HOME"
        return
    fi
    if [[ -n "${JAVA_HOME_21_X64:-}" && -x "${JAVA_HOME_21_X64}/bin/java" ]]; then
        printf '%s\n' "$JAVA_HOME_21_X64"
        return
    fi
    if [[ -n "${JAVA_HOME:-}" && -x "${JAVA_HOME}/bin/java" ]]; then
        home="$JAVA_HOME"
        bin="${JAVA_HOME}/bin/java"
    elif command -v java >/dev/null 2>&1; then
        bin=$(command -v java)
        home=$(java_home_of "$bin")
    else
        echo "java is required to build RPEngine" >&2
        exit 1
    fi
    major=$(java_major "$bin")
    if [[ "$major" -ge 21 && "$major" -le 23 ]]; then
        printf '%s\n' "$home"
        return
    fi
    echo "RPEngine's Gradle 8.10.2 does not run on Java ${major}. Set JAVA21_HOME to a JDK 21." >&2
    exit 1
}

current_java_home() {
    local bin
    if [[ -n "${JAVA_HOME:-}" && -x "${JAVA_HOME}/bin/java" ]]; then
        printf '%s\n' "$JAVA_HOME"
        return
    fi
    if command -v java >/dev/null 2>&1; then
        bin=$(command -v java)
        java_home_of "$bin"
        return
    fi
    echo "java is required to build RPE Paintball" >&2
    exit 1
}

jar_count() {
    local pattern="$1"
    find "$OUT" -maxdepth 1 -type f -name "$pattern" | wc -l | tr -d ' '
}

# True when the shadow jar relocated its libraries. The plain jar has the
# same plugin.yml and is not what the server loads.
# The listing is read whole. unzip | grep -q under pipefail exits 141: grep
# closes the pipe after the first hit and unzip dies with SIGPIPE.
jar_has_prefix() {
    local jar="$1"
    local prefix="$2"
    local listing
    if command -v python3 >/dev/null 2>&1; then
        python3 -c 'import sys, zipfile
z = zipfile.ZipFile(sys.argv[1])
prefix = sys.argv[2]
sys.exit(0 if any(name.startswith(prefix) for name in z.namelist()) else 1)' "$jar" "$prefix"
        return
    fi
    if command -v unzip >/dev/null 2>&1; then
        listing=$(unzip -Z1 "$jar" 2>/dev/null || unzip -l "$jar")
    else
        echo "python3 or unzip is required to inspect a jar" >&2
        exit 1
    fi
    case "$listing" in
        *"$prefix"*) return 0 ;;
        *) return 1 ;;
    esac
}

checkout_commit() {
    local repo="$1"
    local commit="$2"
    local work="$3"
    echo "Fetching ${repo} ${commit}"
    git init -q "$work"
    git -C "$work" remote add origin "$repo"
    git -C "$work" -c advice.detachedHead=false fetch --depth 1 origin "$commit"
    git -C "$work" checkout --detach FETCH_HEAD
    local head_sha
    head_sha=$(git -C "$work" rev-parse HEAD)
    if [[ "$head_sha" != "$commit" ]]; then
        echo "Checkout is ${head_sha}, expected ${commit}" >&2
        exit 1
    fi
    chmod +x "${work}/gradlew"
}

# Maven Central 429s and dropped connections are retried. A compile error
# still fails immediately. See scripts/gradle-retry.sh.
gradle_shadow() {
    local work="$1"
    local java_home="$2"
    local label="$3"
    echo "Building ${label} with Java $(java_version_line "${java_home}/bin/java")"
    (
        export JAVA_HOME="$java_home"
        export PATH="${JAVA_HOME}/bin:${PATH}"
        cd "$work"
        gradle_retry ./gradlew --no-daemon shadowJar
    )
}

# One shadow jar under build/libs. Prints its path.
find_one_jar() {
    local libs="$1"
    local pattern="$2"
    local label="$3"
    local built=()
    local jar
    while IFS= read -r jar; do
        built+=("$jar")
    done < <(find "$libs" -maxdepth 1 -type f -name "$pattern" ! -name '*-sources.jar' ! -name '*-javadoc.jar' | sort)
    if [[ ${#built[@]} -ne 1 ]]; then
        echo "Expected one ${label} jar, found ${#built[@]}" >&2
        exit 1
    fi
    printf '%s\n' "${built[0]}"
}

RPENGINE_REPO=$(lock_get "$LOCK_FILE" RPENGINE_REPO)
RPENGINE_COMMIT=$(lock_get "$LOCK_FILE" RPENGINE_COMMIT)
RPE_PAINTBALL_VERSION=$(lock_get "$LOCK_FILE" RPE_PAINTBALL_VERSION)
RPE_PAINTBALL_REPO=$(lock_get "$LOCK_FILE" RPE_PAINTBALL_REPO)
RPE_PAINTBALL_COMMIT=$(lock_get "$LOCK_FILE" RPE_PAINTBALL_COMMIT)
REPLACE_GLOBS=$(lock_get "$LOCK_FILE" REPLACE_GLOBS)

if grep -E '^(RPENGINE_VERSION|RPENGINE_URL|RPENGINE_SHA256|RPENGINE_JAR)=' "$LOCK_FILE" >/dev/null; then
    echo "RPEngine is built from RPENGINE_REPO and RPENGINE_COMMIT. Remove the release pin." >&2
    exit 1
fi
[[ "$RPENGINE_REPO" == https://*.git ]] || { echo "RPENGINE_REPO must be an https git URL" >&2; exit 1; }
[[ "$RPENGINE_COMMIT" =~ ^[0-9a-f]{40}$ ]] || { echo "RPENGINE_COMMIT is not a 40 character SHA" >&2; exit 1; }
[[ "$RPE_PAINTBALL_VERSION" =~ ^[0-9]+(\.[0-9]+)*$ ]] || {
    echo "RPE_PAINTBALL_VERSION is not a version: ${RPE_PAINTBALL_VERSION}" >&2
    exit 1
}
[[ "$RPE_PAINTBALL_REPO" == https://*.git ]] || { echo "RPE_PAINTBALL_REPO must be an https git URL" >&2; exit 1; }
[[ "$RPE_PAINTBALL_COMMIT" =~ ^[0-9a-f]{40}$ ]] || { echo "RPE_PAINTBALL_COMMIT is not a 40 character SHA" >&2; exit 1; }
[[ -n "$REPLACE_GLOBS" ]] || { echo "REPLACE_GLOBS is empty" >&2; exit 1; }

mkdir -p "$OUT"
OUT="$(cd "$OUT" && pwd)"
lock_id=$(sha256_of "$LOCK_FILE")
# A partial build preserves the other jar without verifying its lock.
targets=(engine paintball)
if [[ "$ONLY" != all ]]; then
    targets=("$ONLY")
fi
cache_ok=1
for target in "${targets[@]}"; do
    stamp="${OUT}/.stamp-${target}"
    case "$target" in
        engine) pattern='RPEngine-*.jar' ;;
        paintball) pattern='RPE-paintball-*.jar' ;;
    esac
    if [[ ! -f "$stamp" || "$(cat "$stamp")" != "$lock_id" || "$(jar_count "$pattern")" != 1 ]]; then
        cache_ok=0
    fi
done
if [[ "$cache_ok" -eq 1 && -f "${OUT}/.bundled-replace" ]]; then
    echo "Bundled plugins already match ${LOCK_FILE}"
    exit 0
fi

printf '%s\n' "$REPLACE_GLOBS" | tr ' ' '\n' | while IFS= read -r glob; do
    [[ -z "$glob" ]] && continue
    if [[ ! "$glob" =~ ^[A-Za-z0-9._*-]+\.jar$ ]]; then
        echo "Refusing plugin replace pattern: ${glob}" >&2
        exit 1
    fi
done

for target in "${targets[@]}"; do
    rm -f "${OUT}/.stamp-${target}"
done
case "$ONLY" in
    engine)
        find "$OUT" -maxdepth 1 -type f \( -name 'RPEngine-*.jar' -o -name 'rp-engine-*.jar' -o -name '*.part' \) -delete
        ;;
    paintball)
        find "$OUT" -maxdepth 1 -type f \( -name 'RPE-paintball-*.jar' -o -name '*.part' \) -delete
        ;;
    all)
        find "$OUT" -maxdepth 1 -type f \( -name '*.jar' -o -name '*.part' \) -delete
        ;;
esac

if [[ -z "${GRADLE_USER_HOME:-}" ]]; then
    GRADLE_USER_HOME="${ROOT_DIR}/build/bundled-gradle"
    export GRADLE_USER_HOME
fi
mkdir -p "$GRADLE_USER_HOME"

cleanups=()
cleanup_work() {
    local dir
    if [[ ${#cleanups[@]} -eq 0 ]]; then
        return 0
    fi
    for dir in "${cleanups[@]}"; do
        rm -rf "$dir"
    done
}
trap cleanup_work EXIT

# mktemp runs in this shell. A command substitution would drop the directory
# from cleanups, and the checkout would outlive the script.
alloc_work() {
    local dir
    dir=$(mktemp -d "${TMPDIR:-/tmp}/bundled-plugin.XXXXXX")
    cleanups+=("$dir")
    WORK_DIR="$dir"
}

# The Gradle archive is rp-engine-<version>.jar. The plain jar is the same
# name when both tasks run, so keep the one that contains the relocated
# libraries.
pick_engine_jar() {
    local libs="$1"
    local jar
    local candidates=()
    local shadows=()
    while IFS= read -r jar; do
        candidates+=("$jar")
        if jar_has_prefix "$jar" "ai/resourcepack/engine/libs/"; then
            shadows+=("$jar")
        fi
    done < <(find "$libs" -maxdepth 1 -type f \
        \( -name 'rp-engine-*.jar' -o -name 'RPEngine-*.jar' \) \
        ! -name '*-sources.jar' ! -name '*-javadoc.jar' | sort)
    if [[ ${#shadows[@]} -ne 1 ]]; then
        echo "Expected one RPEngine shadow jar, found ${#shadows[@]} (jars ${#candidates[@]})" >&2
        exit 1
    fi
    printf '%s\n' "${shadows[0]}"
}

build_engine() {
    local java_home built version dest
    java_home=$(engine_java_home)
    alloc_work
    checkout_commit "$RPENGINE_REPO" "$RPENGINE_COMMIT" "$WORK_DIR"
    gradle_shadow "$WORK_DIR" "$java_home" "RPEngine"
    built=$(pick_engine_jar "${WORK_DIR}/build/libs")
    if [[ "$(plugin_yml_field "$built" name)" != "RPEngine" ]]; then
        echo "Built jar is not RPEngine" >&2
        exit 1
    fi
    version=$(plugin_yml_field "$built" version)
    if [[ ! "$version" =~ ^[0-9]+(\.[0-9]+)*$ ]]; then
        echo "RPEngine plugin.yml version is not a version: ${version}" >&2
        exit 1
    fi
    dest="${OUT}/RPEngine-${version}.jar"
    cp -f "$built" "$dest"
    chmod 644 "$dest"
    BUILT_ENGINE_JAR="$dest"
    echo "RPEngine ${version} from ${RPENGINE_COMMIT} ($(basename "$dest"))"
}

build_paintball() {
    local engine_jar="$1"
    local java_home built
    if [[ ! -f "$engine_jar" ]]; then
        echo "ENGINE_JAR is not a file: ${engine_jar}" >&2
        exit 1
    fi
    java_home=$(current_java_home)
    alloc_work
    checkout_commit "$RPE_PAINTBALL_REPO" "$RPE_PAINTBALL_COMMIT" "$WORK_DIR"
    echo "Compiling RPE Paintball against ${engine_jar}"
    ENGINE_JAR="$engine_jar" gradle_shadow "$WORK_DIR" "$java_home" "RPE Paintball"
    built=$(find_one_jar "${WORK_DIR}/build/libs" 'RPE-paintball-*.jar' 'RPE-paintball')
    if [[ "$(plugin_yml_field "$built" name)" != "RPEPaintball" || "$(plugin_yml_field "$built" version)" != "$RPE_PAINTBALL_VERSION" ]]; then
        echo "Built jar is not RPEPaintball ${RPE_PAINTBALL_VERSION}" >&2
        exit 1
    fi
    cp -f "$built" "${OUT}/$(basename "$built")"
    chmod 644 "${OUT}/$(basename "$built")"
    echo "RPE Paintball ${RPE_PAINTBALL_VERSION} from ${RPE_PAINTBALL_COMMIT} ($(basename "$built"))"
}

BUILT_ENGINE_JAR=""
engine_jar=""
if [[ "$ONLY" == "all" || "$ONLY" == "engine" ]]; then
    build_engine
    engine_jar="$BUILT_ENGINE_JAR"
fi
if [[ "$ONLY" == "all" || "$ONLY" == "paintball" ]]; then
    if [[ -z "$engine_jar" ]]; then
        engine_jar="${ENGINE_JAR:-}"
    fi
    if [[ -z "$engine_jar" ]]; then
        echo "Set ENGINE_JAR to the built RPEngine jar so RPE Paintball compiles against it." >&2
        exit 1
    fi
    build_paintball "$engine_jar"
fi

{
    printf '%s\n' "$REPLACE_GLOBS" | tr ' ' '\n'
} > "${OUT}/.bundled-replace"
chmod 644 "${OUT}/.bundled-replace"
for target in "${targets[@]}"; do
    printf '%s\n' "$lock_id" > "${OUT}/.stamp-${target}"
done
echo "Bundled plugins written to ${OUT}"
