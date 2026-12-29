#!/usr/bin/env bash
# Regression test: mc-plugin-update's plugin_ok must match the version
# literally (dots in semver are not regex wildcards) and at a version boundary
# (so v1.2.3-alpha.1, v1.2.30, or v1.2.3+build.1 do not match v1.2.3).
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCRIPT="${ROOT_DIR}/deploy/bin/mc-plugin-update"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

# shellcheck disable=SC2034 # referenced by the extracted plugin_ok function
NAME="DeathBanPro"
# shellcheck disable=SC2034
version="1.2.3"
MC_DATA="${WORK}/data"
mkdir -p "${MC_DATA}/logs"

# Extract plugin_ok directly from the script under test.
eval "$(sed -n '/^plugin_ok()/,/^}/p' "${SCRIPT}")"

printf '[00:00:00] [Server thread/INFO]: [DeathBanPro] Enabling DeathBanPro v1x2x3\n' \
    > "${MC_DATA}/logs/latest.log"
if plugin_ok; then
    echo "plugin-ok: FAIL — regex dot matched v1x2x3 instead of literal v1.2.3" >&2
    exit 1
fi

for wrong in "1.2.3-alpha.1" "1.2.30" "1.2.3.1" "1.2.3+build.1"; do
    printf '[00:00:00] [Server thread/INFO]: [DeathBanPro] Enabling DeathBanPro v%s\n' "${wrong}" \
        > "${MC_DATA}/logs/latest.log"
    if plugin_ok; then
        echo "plugin-ok: FAIL — prefix matched v${wrong} instead of exact v1.2.3" >&2
        exit 1
    fi
done

printf '[00:00:00] [Server thread/INFO]: [DeathBanPro] Enabling DeathBanPro v1.2.3\n' \
    > "${MC_DATA}/logs/latest.log"
if ! plugin_ok; then
    echo "plugin-ok: FAIL — literal v1.2.3 did not match" >&2
    exit 1
fi

printf '[00:00:00] [Server thread/INFO]: [DeathBanPro] Enabling DeathBanPro v1.2.3\r\n' \
    > "${MC_DATA}/logs/latest.log"
if ! plugin_ok; then
    echo "plugin-ok: FAIL — CRLF-terminated literal v1.2.3 did not match" >&2
    exit 1
fi

printf '[00:00:00] [Server thread/INFO]: [DeathBanPro] Enabling DeathBanPro v1.2.3-alpha.1\n[00:00:01] [Server thread/INFO]: [DeathBanPro] Enabling DeathBanPro v1.2.3\n' \
    > "${MC_DATA}/logs/latest.log"
if ! plugin_ok; then
    echo "plugin-ok: FAIL — exact v1.2.3 after prefix-matching line did not match" >&2
    exit 1
fi

echo "plugin-ok checks passed"
