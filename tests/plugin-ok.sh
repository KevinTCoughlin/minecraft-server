#!/usr/bin/env bash
# Regression test: mc-plugin-update's plugin_ok must match the version
# literally (dots in semver are not regex wildcards).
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

printf '[00:00:00] [Server thread/INFO]: [DeathBanPro] Enabling DeathBanPro v1.2.3\n' \
    > "${MC_DATA}/logs/latest.log"
if ! plugin_ok; then
    echo "plugin-ok: FAIL — literal v1.2.3 did not match" >&2
    exit 1
fi

echo "plugin-ok checks passed"
