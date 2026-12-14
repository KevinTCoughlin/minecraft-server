#!/usr/bin/env bash
# Download the pinned RPEngine release and build RPE Paintball from the pinned
# fork commit. Writes jars and .bundled-replace into --out.
#
#   scripts/fetch-bundled-plugins.sh --out build/bundled-plugins
#
# The lock is docker/bundled-plugins.lock. RPEngine is checked against the
# sha256 in that file. RPE Paintball is compiled from RPE_PAINTBALL_COMMIT.
# The script is what the image build and tests/paper-plugin-boot.sh both run.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck disable=SC1091 # helper lives beside this script and is shellchecked on its own
source "${ROOT_DIR}/scripts/bundled-plugins-lib.sh"

LOCK_FILE="${BUNDLED_PLUGINS_LOCK:-${ROOT_DIR}/docker/bundled-plugins.lock}"
OUT=""
USER_AGENT="${BUNDLED_PLUGINS_USER_AGENT:-minecraft-server-bundled-plugins/1.0 (https://github.com/KevinTCoughlin/minecraft-server)}"

usage() {
    sed -n '2,8p' "$0"
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --out)
            [[ $# -ge 2 ]] || { echo "--out needs a directory" >&2; exit 2; }
            OUT="$2"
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

for tool in curl git; do
    command -v "$tool" >/dev/null 2>&1 || { echo "${tool} is required" >&2; exit 1; }
done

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

plugin_yml() {
    local jar="$1"
    if command -v python3 >/dev/null 2>&1; then
        python3 -c 'import sys, zipfile
print(zipfile.ZipFile(sys.argv[1]).read("plugin.yml").decode())' "$jar"
    elif command -v unzip >/dev/null 2>&1; then
        unzip -p "$jar" plugin.yml
    else
        echo "python3 or unzip is required to read plugin.yml" >&2
        exit 1
    fi
}

yml_field() {
    local jar="$1"
    local field="$2"
    local line
    line=$(plugin_yml "$jar" | grep -E "^${field}:" | head -n 1 || true)
    line=${line#*:}
    # shellcheck disable=SC2001 # strip quotes and whitespace from one field
    printf '%s\n' "$line" | sed "s/[[:space:]'\"]//g"
}

# Major version from `java -version` (21 from "21.0.13", 25 from "25.0.5").
java_major() {
    local bin="$1"
    "$bin" -version 2>&1 | head -n 1 | cut -d'"' -f2 | cut -d'.' -f1
}

# Paintball's Gradle 8.10.2 cannot run on Java 25. Only a JDK 21 is accepted.
# Prints the JDK home, or nothing when none is installed.
pick_build_java() {
    local candidate major
    if [[ -n "${BUNDLED_JAVA_HOME:-}" ]]; then
        if [[ ! -x "${BUNDLED_JAVA_HOME}/bin/java" ]]; then
            echo "BUNDLED_JAVA_HOME has no bin/java: ${BUNDLED_JAVA_HOME}" >&2
            exit 1
        fi
        major=$(java_major "${BUNDLED_JAVA_HOME}/bin/java")
        if [[ "$major" != "21" ]]; then
            echo "BUNDLED_JAVA_HOME is Java ${major}. RPE Paintball's Gradle 8.10.2 needs Java 21." >&2
            exit 1
        fi
        printf '%s\n' "$BUNDLED_JAVA_HOME"
        return 0
    fi
    for candidate in \
        "${JAVA_HOME:-}" \
        /usr/lib/jvm/java-21-openjdk-amd64 \
        /usr/lib/jvm/java-21-openjdk-arm64 \
        /opt/java/openjdk
    do
        [[ -n "$candidate" && -x "${candidate}/bin/java" ]] || continue
        major=$(java_major "${candidate}/bin/java")
        if [[ "$major" == "21" ]]; then
            printf '%s\n' "$candidate"
            return 0
        fi
    done
}

# Linux x64 host with no JDK 21. The tarball pin is in the lock file.
install_temurin_21() {
    local url sha dest stamp archive java_bin major
    url=$(lock_get "$LOCK_FILE" TEMURIN_21_URL)
    sha=$(lock_get "$LOCK_FILE" TEMURIN_21_SHA256)
    [[ "$url" == https://* ]] || { echo "TEMURIN_21_URL must be https" >&2; exit 1; }
    [[ "$sha" =~ ^[0-9a-f]{64}$ ]] || { echo "TEMURIN_21_SHA256 is not 64 hex characters" >&2; exit 1; }
    if [[ "$(uname -s)" != "Linux" || "$(uname -m)" != "x86_64" ]]; then
        echo "RPE Paintball needs JDK 21. Set BUNDLED_JAVA_HOME to one. The pinned Temurin JDK is Linux x86_64." >&2
        exit 1
    fi
    dest="${ROOT_DIR}/build/bundled-jdk-21"
    stamp="${dest}/.sha256"
    java_bin=""
    if [[ -d "$dest" ]]; then
        while IFS= read -r candidate; do
            java_bin=$candidate
            break
        done < <(find "$dest" -type f -path '*/bin/java' 2>/dev/null || true)
    fi
    if [[ -n "$java_bin" && -x "$java_bin" && -f "$stamp" && "$(cat "$stamp")" == "$sha" ]]; then
        dirname "$(dirname "$java_bin")"
        return 0
    fi
    rm -rf "$dest"
    mkdir -p "$dest"
    archive="${dest}/jdk.tar.gz.part"
    echo "Downloading Temurin 21 (${url})" >&2
    curl -fsSL --retry 5 --retry-all-errors --retry-delay 2 \
        -A "$USER_AGENT" \
        -o "$archive" \
        "$url"
    if [[ "$(sha256_of "$archive")" != "$sha" ]]; then
        rm -rf "$dest"
        echo "Temurin 21 archive has the wrong SHA-256" >&2
        exit 1
    fi
    tar -xzf "$archive" -C "$dest"
    rm -f "$archive"
    java_bin=""
    while IFS= read -r candidate; do
        java_bin=$candidate
        break
    done < <(find "$dest" -type f -path '*/bin/java' 2>/dev/null || true)
    if [[ -z "$java_bin" || ! -x "$java_bin" ]]; then
        rm -rf "$dest"
        echo "Temurin 21 archive has no bin/java" >&2
        exit 1
    fi
    major=$(java_major "$java_bin")
    if [[ "$major" != "21" ]]; then
        rm -rf "$dest"
        echo "Temurin archive runs as Java ${major}, expected 21" >&2
        exit 1
    fi
    printf '%s\n' "$sha" > "$stamp"
    dirname "$(dirname "$java_bin")"
}

RPENGINE_VERSION=$(lock_get "$LOCK_FILE" RPENGINE_VERSION)
RPENGINE_JAR=$(lock_get "$LOCK_FILE" RPENGINE_JAR)
RPENGINE_URL=$(lock_get "$LOCK_FILE" RPENGINE_URL)
RPENGINE_SHA256=$(lock_get "$LOCK_FILE" RPENGINE_SHA256)
RPE_PAINTBALL_VERSION=$(lock_get "$LOCK_FILE" RPE_PAINTBALL_VERSION)
RPE_PAINTBALL_REPO=$(lock_get "$LOCK_FILE" RPE_PAINTBALL_REPO)
RPE_PAINTBALL_COMMIT=$(lock_get "$LOCK_FILE" RPE_PAINTBALL_COMMIT)
REPLACE_GLOBS=$(lock_get "$LOCK_FILE" REPLACE_GLOBS)

[[ "$RPENGINE_VERSION" =~ ^[0-9]+(\.[0-9]+)*$ ]] || { echo "RPENGINE_VERSION is not a version: ${RPENGINE_VERSION}" >&2; exit 1; }
[[ "$RPENGINE_JAR" =~ ^[A-Za-z0-9._-]+\.jar$ ]] || { echo "RPENGINE_JAR is not a jar name: ${RPENGINE_JAR}" >&2; exit 1; }
[[ "$RPENGINE_URL" == https://* ]] || { echo "RPENGINE_URL must be https" >&2; exit 1; }
[[ "$RPENGINE_SHA256" =~ ^[0-9a-f]{64}$ ]] || { echo "RPENGINE_SHA256 is not 64 hex characters" >&2; exit 1; }
[[ "$(basename "$RPENGINE_URL")" == "$RPENGINE_JAR" ]] || {
    echo "RPENGINE_URL does not end in ${RPENGINE_JAR}" >&2
    exit 1
}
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
if [[ -f "${OUT}/.stamp" && "$(cat "${OUT}/.stamp")" == "$lock_id" && -s "${OUT}/${RPENGINE_JAR}" && -f "${OUT}/.bundled-replace" ]]; then
    paintball_count=$(find "$OUT" -maxdepth 1 -type f -name 'RPE-paintball-*.jar' | wc -l | tr -d ' ')
    cached_sha=$(sha256_of "${OUT}/${RPENGINE_JAR}")
    if [[ "$paintball_count" == "1" && "$cached_sha" == "$RPENGINE_SHA256" ]]; then
        echo "Bundled plugins already match ${LOCK_FILE}"
        exit 0
    fi
fi

printf '%s\n' "$REPLACE_GLOBS" | tr ' ' '\n' | while IFS= read -r glob; do
    [[ -z "$glob" ]] && continue
    if [[ ! "$glob" =~ ^[A-Za-z0-9._*-]+\.jar$ ]]; then
        echo "Refusing plugin replace pattern: ${glob}" >&2
        exit 1
    fi
done

find "$OUT" -maxdepth 1 -type f \( -name '*.jar' -o -name '*.part' \) -delete

part="${OUT}/${RPENGINE_JAR}.part"
echo "Downloading ${RPENGINE_URL}"
curl -fsSL --retry 5 --retry-all-errors --retry-delay 2 \
    -A "$USER_AGENT" \
    -o "$part" \
    "$RPENGINE_URL"
got=$(sha256_of "$part")
if [[ "$got" != "$RPENGINE_SHA256" ]]; then
    rm -f "$part"
    echo "${RPENGINE_URL} has SHA-256 ${got}, expected ${RPENGINE_SHA256}" >&2
    exit 1
fi
if [[ "$(yml_field "$part" name)" != "RPEngine" || "$(yml_field "$part" version)" != "$RPENGINE_VERSION" ]]; then
    rm -f "$part"
    echo "${RPENGINE_JAR} is not RPEngine ${RPENGINE_VERSION}" >&2
    exit 1
fi
mv -f "$part" "${OUT}/${RPENGINE_JAR}"
chmod 644 "${OUT}/${RPENGINE_JAR}"
echo "RPEngine ${RPENGINE_VERSION} sha256 ${got}"

work=$(mktemp -d "${TMPDIR:-/tmp}/rpe-paintball.XXXXXX")
cleanup_work() {
    rm -rf "$work"
}
trap cleanup_work EXIT

echo "Fetching ${RPE_PAINTBALL_REPO} ${RPE_PAINTBALL_COMMIT}"
git init -q "$work"
git -C "$work" remote add origin "$RPE_PAINTBALL_REPO"
git -C "$work" -c advice.detachedHead=false fetch --depth 1 origin "$RPE_PAINTBALL_COMMIT"
git -C "$work" checkout --detach FETCH_HEAD
head_sha=$(git -C "$work" rev-parse HEAD)
if [[ "$head_sha" != "$RPE_PAINTBALL_COMMIT" ]]; then
    echo "Checkout is ${head_sha}, expected ${RPE_PAINTBALL_COMMIT}" >&2
    exit 1
fi
chmod +x "${work}/gradlew"

build_java=$(pick_build_java)
if [[ -z "$build_java" ]]; then
    build_java=$(install_temurin_21)
fi
if [[ -z "$build_java" || ! -x "${build_java}/bin/java" ]]; then
    echo "No JDK 21 for the RPE Paintball build" >&2
    exit 1
fi
export JAVA_HOME="$build_java"
export PATH="${JAVA_HOME}/bin:${PATH}"
echo "Building RPE Paintball with Java $("${JAVA_HOME}/bin/java" -version 2>&1 | head -n 1)"
if [[ -z "${GRADLE_USER_HOME:-}" ]]; then
    GRADLE_USER_HOME="${ROOT_DIR}/build/bundled-gradle"
    export GRADLE_USER_HOME
fi
mkdir -p "$GRADLE_USER_HOME"
(
    cd "$work"
    ./gradlew --no-daemon shadowJar
)

built=()
while IFS= read -r jar; do
    built+=("$jar")
done < <(find "${work}/build/libs" -maxdepth 1 -type f -name 'RPE-paintball-*.jar' ! -name '*-sources.jar' ! -name '*-javadoc.jar' | sort)
if [[ ${#built[@]} -ne 1 ]]; then
    echo "Expected one RPE-paintball jar, found ${#built[@]}" >&2
    exit 1
fi
if [[ "$(yml_field "${built[0]}" name)" != "RPEPaintball" || "$(yml_field "${built[0]}" version)" != "$RPE_PAINTBALL_VERSION" ]]; then
    echo "Built jar is not RPEPaintball ${RPE_PAINTBALL_VERSION}" >&2
    exit 1
fi
cp -f "${built[0]}" "${OUT}/$(basename "${built[0]}")"
chmod 644 "${OUT}/$(basename "${built[0]}")"
echo "RPE Paintball ${RPE_PAINTBALL_VERSION} from ${RPE_PAINTBALL_COMMIT} ($(basename "${built[0]}"))"

{
    printf '%s\n' "$REPLACE_GLOBS" | tr ' ' '\n'
} > "${OUT}/.bundled-replace"
chmod 644 "${OUT}/.bundled-replace"
printf '%s\n' "$lock_id" > "${OUT}/.stamp"
echo "Bundled plugins written to ${OUT}"
