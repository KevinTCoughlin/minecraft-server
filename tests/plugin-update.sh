#!/usr/bin/env bash
# Regression checks for mc-plugin-update:
# 1) Large CRLF checksums asset must not SIGPIPE under pipefail or miss CRLF entries.
# 2) Backup pruning must handle MC_BACKUP_DIR containing spaces without xargs word-splitting.
# 3) Post-restart enable log lookup must match version literally (not as BRE regex).
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCRIPT="${ROOT_DIR}/deploy/bin/mc-plugin-update"
WORK=""

cleanup() {
    if [[ -n "$WORK" ]]; then
        rm -rf "$WORK"
    fi
}
trap cleanup EXIT

fail() {
    echo "plugin-update: $*" >&2
    exit 1
}

if ! readlink -f "$SCRIPT" >/dev/null 2>&1 || ! command -v jq >/dev/null 2>&1; then
    echo "Plugin update checks skipped (need readlink -f and jq)"
    exit 0
fi

WORK="$(mktemp -d)"
home="${WORK}/home"
data="${WORK}/mc data"
backups="${WORK}/mc backups"
mkdir -p "${home}" "${data}/plugins" "${data}/logs" "${backups}" "${WORK}/fakebin" "${WORK}/mcbin"

# Pre-seed 8 older pre-plugin backups so pruning must remove the 2 oldest after creating the 9th.
for i in 1 2 3 4 5 6 7 8; do
    f="${backups}/pre-plugin-2026010${i}-000000.tar.zst"
    : > "$f"
    touch -t "2026010${i}0000" "$f"
done

jar_payload="fake-plugin-jar-bytes"
printf '%s' "$jar_payload" > "${WORK}/release.jar"
if command -v sha256sum >/dev/null 2>&1; then
    jar_sha="$(sha256sum "${WORK}/release.jar" | awk '{print $1}')"
else
    jar_sha="$(shasum -a 256 "${WORK}/release.jar" | awk '{print $1}')"
    cat > "${WORK}/fakebin/sha256sum" <<'FAKE'
#!/bin/bash
exec shasum -a 256 "$@"
FAKE
fi

cat > "${WORK}/fakebin/flock" <<'FAKE'
#!/bin/bash
exit 0
FAKE
cat > "${WORK}/fakebin/tar" <<'FAKE'
#!/bin/bash
set -euo pipefail
out=""
while (($#)); do
    if [[ "$1" == "-cf" ]]; then
        out="$2"
        shift 2
    else
        shift
    fi
done
[[ -n "$out" ]] && printf 'fake-tar\n' > "$out"
FAKE
real_stat="$(command -v stat)"
cat > "${WORK}/fakebin/stat" <<FAKE
#!/bin/bash
if [[ "\${1:-}" == "-c" && "\${2:-}" == "%Y" ]]; then
    date +%s
    exit 0
fi
exec "${real_stat}" "\$@"
FAKE
if ! date -Is >/dev/null 2>&1; then
    real_date="$(command -v date)"
    cat > "${WORK}/fakebin/date" <<FAKE
#!/bin/bash
if [[ "\${1:-}" == "-Is" ]]; then
    shift
    exec "${real_date}" -Iseconds "\$@"
fi
exec "${real_date}" "\$@"
FAKE
fi
cat > "${WORK}/fakebin/systemctl" <<'FAKE'
#!/bin/bash
exit 0
FAKE
cat > "${WORK}/mcbin/mc-players" <<'FAKE'
#!/bin/bash
echo "humans=0"
FAKE

cat > "${WORK}/fakebin/curl" <<'FAKE'
#!/bin/bash
set -euo pipefail
out=""
url=""
while (($#)); do
    case "$1" in
        -o) out="$2"; shift 2 ;;
        -H|--max-time) shift 2 ;;
        -*) shift ;;
        *) url="$1"; shift ;;
    esac
done
case "$url" in
    */releases*)
        jq -n --arg tag "${FAKE_TAG:?}" --arg jar "${FAKE_JAR:?}" \
            '[{
                draft: false,
                prerelease: false,
                tag_name: $tag,
                published_at: "2026-04-01T00:00:00Z",
                assets: [
                    {name: $jar, browser_download_url: "https://example.invalid/download.jar"},
                    {name: "SHA256SUMS.txt", browser_download_url: "https://example.invalid/SHA256SUMS.txt"}
                ]
            }]'
        ;;
    *SHA256SUMS.txt)
        # Emit CRLF matching line first, then >128KB of extra lines so piping into head -1 triggers SIGPIPE.
        printf '%s  %s\r\n' "${FAKE_SHA:?}" "${FAKE_JAR:?}"
        awk 'BEGIN {
            pad = "0000000000000000000000000000000000000000000000000000000000000000"
            for (i = 0; i < 2000; i++) printf "%s  other-plugin-file.jar\r\n", pad
        }'
        ;;
    *download.jar)
        cp "${FAKE_JAR_FILE:?}" "$out"
        ;;
    *)
        echo "unexpected curl url: $url" >&2
        exit 1
        ;;
esac
FAKE
chmod 755 "${WORK}/fakebin/"* "${WORK}/mcbin/"*

# Case 1: Large CRLF checksums asset, spaced MC_BACKUP_DIR, and version with literal dot
# where earlier log lines match regex v1.2.3 (v1x2x3) and prefix v1.2.3 (v1.2.3-alpha.1)
# before exact literal v1.2.3.
cat > "${data}/logs/latest.log" <<'EOF'
[00:00:00] [Server thread/INFO]: [DeathBanPro] Enabling DeathBanPro v1x2x3
[00:00:00] [Server thread/INFO]: [DeathBanPro] Enabling DeathBanPro v1.2.3-alpha.1
[00:00:01] [Server thread/INFO]: [DeathBanPro] Enabling DeathBanPro v1.2.3
[00:00:02] [Server thread/INFO]: Done (1.234s)! For help, type "help"
EOF

rc=0
out="$(env -u MC_LOCK -u XDG_STATE_HOME \
    HOME="$home" MC_WORLD=dev MC_UPDATES=1 MC_DATA="$data" MC_BACKUP_DIR="$backups" \
    MC_BIN="${WORK}/mcbin" MC_HEALTH_TRIES=1 MC_HEALTH_SLEEP=0 \
    PATH="${WORK}/fakebin:${PATH}" \
    FAKE_TAG="v1.2.3" FAKE_JAR="DeathBanPro-1.2.3.jar" \
    FAKE_SHA="$jar_sha" FAKE_JAR_FILE="${WORK}/release.jar" \
    "$SCRIPT" --now 2>&1)" || rc=$?
[[ "$rc" -eq 0 ]] || fail "mc-plugin-update exited ${rc}: ${out}"

grep -Fq 'expected sha256 from checksums asset' <<<"$out" \
    || fail "CRLF checksums asset was not parsed or SIGPIPEd: ${out}"
grep -Fq 'Enabling DeathBanPro v1.2.3' <<<"$out" \
    || fail "post-restart log did not match literal v1.2.3: ${out}"
if grep -Fq 'Enabling DeathBanPro v1x2x3' <<<"$out"; then
    fail "post-restart log matched regex v1x2x3 instead of literal v1.2.3: ${out}"
fi
if grep -Fq 'Enabling DeathBanPro v1.2.3-alpha.1' <<<"$out"; then
    fail "post-restart log matched prefix v1.2.3-alpha.1 instead of exact v1.2.3: ${out}"
fi
remaining=$(find "$backups" -maxdepth 1 -name 'pre-plugin-*.tar.zst' | wc -l | tr -d ' ')
[[ "$remaining" -eq 7 ]] \
    || fail "expected 7 pre-plugin backups after pruning spaced MC_BACKUP_DIR, got ${remaining}"

# Case 2: Checksum mismatch from CRLF checksums asset must abort (proving verification ran).
if env -u MC_LOCK -u XDG_STATE_HOME \
    HOME="$home" MC_WORLD=dev MC_UPDATES=1 MC_DATA="$data" MC_BACKUP_DIR="$backups" \
    MC_BIN="${WORK}/mcbin" MC_HEALTH_TRIES=1 MC_HEALTH_SLEEP=0 \
    PATH="${WORK}/fakebin:${PATH}" \
    FAKE_TAG="v1.2.4" FAKE_JAR="DeathBanPro-1.2.4.jar" \
    FAKE_SHA="$(printf 'f%.0s' {1..64})" FAKE_JAR_FILE="${WORK}/release.jar" \
    "$SCRIPT" --now >/dev/null 2>&1; then
    fail "mismatched CRLF checksums asset should have failed verification"
fi

echo "Plugin update checks passed"
