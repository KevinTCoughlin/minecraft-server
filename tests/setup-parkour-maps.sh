#!/usr/bin/env bash
# Regression test for scripts/setup-parkour-maps.sh:
# 1. ((skipped++)) / ((installed++)) from 0 must not abort under set -e.
# 2. Early exit during map extraction must clean up the temp dir without
#    failing with an unbound-variable error in the EXIT trap.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCRIPT="${ROOT_DIR}/scripts/setup-parkour-maps.sh"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

fail() {
    echo "setup-parkour-maps: $*" >&2
    exit 1
}

stage_repo() {
    local dir="$1"
    mkdir -p "${dir}/scripts" "${dir}/server"
    cp "${SCRIPT}" "${dir}/scripts/setup-parkour-maps.sh"
    chmod 755 "${dir}/scripts/setup-parkour-maps.sh"
}

# 1. Skipping an existing map in --dry-run must increment skipped from 0
#    without aborting under set -e, and continue to remaining maps.
CASE1="${WORK}/case1"
stage_repo "${CASE1}"
mkdir -p "${CASE1}/server/parkour-spiral"
STUB1="${WORK}/stub1"
mkdir -p "${STUB1}"
cat > "${STUB1}/tmux" <<'EOF'
#!/usr/bin/env bash
exit 1
EOF
chmod 755 "${STUB1}/tmux"

out1=""
if ! out1=$(PATH="${STUB1}:${PATH}" "${CASE1}/scripts/setup-parkour-maps.sh" --dry-run 2>&1); then
    fail "dry-run with existing map exited non-zero: ${out1}"
fi
grep -Fq "SKIP: parkour-spiral (already exists)" <<<"${out1}" \
    || fail "expected SKIP line, got: ${out1}"
grep -Fq "WOULD INSTALL: parkour-paradise" <<<"${out1}" \
    || fail "script stopped before remaining maps: ${out1}"
grep -Fq "Setup complete: 0 installed, 1 skipped" <<<"${out1}" \
    || fail "expected summary with 1 skipped, got: ${out1}"

# 2. Installing a first map (installed 0 -> 1) and skipping an existing one
#    must succeed and clean up temp directories.
CASE2="${WORK}/case2"
stage_repo "${CASE2}"
mkdir -p "${CASE2}/server/parkour-spiral-3" \
    "${CASE2}/server/parkour-volcano" \
    "${CASE2}/server/parkour-pyramid" \
    "${CASE2}/server/parkour-paradise"

FIXTURE_SRC="${WORK}/fixture-map"
mkdir -p "${FIXTURE_SRC}/ParkourSpiral"
printf 'level-data\n' > "${FIXTURE_SRC}/ParkourSpiral/level.dat"
FIXTURE_ZIP="${WORK}/fixture.zip"
python3 - "${FIXTURE_SRC}" "${FIXTURE_ZIP}" <<'PY'
import os, sys, zipfile
src, dst = sys.argv[1], sys.argv[2]
with zipfile.ZipFile(dst, "w") as zf:
    for root, _, files in os.walk(src):
        for f in files:
            full = os.path.join(root, f)
            zf.write(full, os.path.relpath(full, src))
PY

STUB2="${WORK}/stub2"
mkdir -p "${STUB2}"
cat > "${STUB2}/curl" <<EOF
#!/usr/bin/env bash
out=""
while [[ \$# -gt 0 ]]; do
    if [[ "\$1" == "-o" ]]; then
        out="\$2"
        shift 2
    else
        shift
    fi
done
cp "${FIXTURE_ZIP}" "\$out"
EOF
cat > "${STUB2}/tmux" <<'EOF'
#!/usr/bin/env bash
exit 1
EOF
chmod 755 "${STUB2}/curl" "${STUB2}/tmux"

out2=""
if ! out2=$(PATH="${STUB2}:${PATH}" "${CASE2}/scripts/setup-parkour-maps.sh" 2>&1); then
    fail "installing first map exited non-zero: ${out2}"
fi
[[ -f "${CASE2}/server/parkour-spiral/level.dat" ]] \
    || fail "parkour-spiral was not installed"
grep -Fq "Setup complete: 1 installed, 4 skipped" <<<"${out2}" \
    || fail "expected 1 installed, 4 skipped, got: ${out2}"

# 3. Early exit on corrupt zip must trigger EXIT cleanup without an
#    unbound-variable error and must not leak .map-install-* directories.
CASE3="${WORK}/case3"
stage_repo "${CASE3}"
STUB3="${WORK}/stub3"
mkdir -p "${STUB3}"
cat > "${STUB3}/curl" <<'EOF'
#!/usr/bin/env bash
out=""
while [[ $# -gt 0 ]]; do
    if [[ "$1" == "-o" ]]; then
        out="$2"
        shift 2
    else
        shift
    fi
done
printf 'not-a-zip\n' > "$out"
EOF
cat > "${STUB3}/tmux" <<'EOF'
#!/usr/bin/env bash
exit 1
EOF
chmod 755 "${STUB3}/curl" "${STUB3}/tmux"

out3=""
if out3=$(PATH="${STUB3}:${PATH}" "${CASE3}/scripts/setup-parkour-maps.sh" 2>&1); then
    fail "corrupt zip unexpectedly succeeded: ${out3}"
fi
if grep -Fq "unbound variable" <<<"${out3}"; then
    fail "EXIT trap hit unbound variable: ${out3}"
fi
leaked=$(find "${CASE3}/server" -maxdepth 1 -name '.map-install-*')
[[ -z "${leaked}" ]] || fail "temp dir leaked after early exit: ${leaked}"

# 4. Every configured download URL must be properly percent-encoded (no raw
#    whitespace) so real curl does not reject it with exit code 3.
CASE4="${WORK}/case4"
stage_repo "${CASE4}"
STUB4="${WORK}/stub4"
mkdir -p "${STUB4}"
REAL_CURL="$(command -v curl)"
URL_LOG="${WORK}/case4-urls.txt"
: > "${URL_LOG}"
cat > "${STUB4}/curl" <<EOF
#!/usr/bin/env bash
out=""
url=""
while [[ \$# -gt 0 ]]; do
    case "\$1" in
        -o) out="\$2"; shift 2 ;;
        -*) shift ;;
        *) url="\$1"; shift ;;
    esac
done
printf '%s\n' "\$url" >> "${URL_LOG}"
if [[ "\$url" == *[[:space:]]* ]]; then
    echo "curl: (3) URL rejected: Malformed input to a URL function" >&2
    exit 3
fi
# Also verify real libcurl's URL parser accepts the path without network I/O.
path="\${url#https://hielkemaps.com}"
rc=0
"${REAL_CURL}" -sS "file:///nonexistent\${path}" >/dev/null 2>&1 || rc=\$?
if [[ "\$rc" -eq 3 ]]; then
    echo "curl: (3) URL rejected by libcurl: \$url" >&2
    exit 3
fi
cp "${FIXTURE_ZIP}" "\$out"
EOF
cat > "${STUB4}/tmux" <<'EOF'
#!/usr/bin/env bash
exit 1
EOF
chmod 755 "${STUB4}/curl" "${STUB4}/tmux"

out4=""
if ! out4=$(PATH="${STUB4}:${PATH}" "${CASE4}/scripts/setup-parkour-maps.sh" 2>&1); then
    fail "setup-parkour-maps failed with URL-validating curl: ${out4}"
fi
grep -Fq "Setup complete: 5 installed, 0 skipped" <<<"${out4}" \
    || fail "expected all 5 maps to install with valid URLs, got: ${out4}"
url_count=$(wc -l < "${URL_LOG}" | tr -d ' ')
[[ "${url_count}" -eq 5 ]] || fail "expected 5 URLs logged, got ${url_count}"

if command -v shellcheck >/dev/null 2>&1; then
    shellcheck -s bash "${SCRIPT}" "${BASH_SOURCE[0]}"
fi

echo "setup-parkour-maps checks passed"
