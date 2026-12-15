#!/usr/bin/env bash
# Lock-file helpers for docker/bundled-plugins.lock.
# Sourced by scripts/fetch-bundled-plugins.sh and tests/paper-plugin-boot.sh.

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    echo "Source this file; it is not a command." >&2
    exit 2
fi

# Print the value of KEY in FILE. Values may be wrapped in double quotes.
# The key must be uppercase letters, digits, and underscores.
lock_get() {
    local file="$1"
    local key="$2"
    local line val

    if [[ ! "$key" =~ ^[A-Z0-9_]+$ ]]; then
        echo "Plugin lock key is not a name: ${key}" >&2
        exit 1
    fi
    if [[ ! -f "$file" ]]; then
        echo "Plugin lock not found: ${file}" >&2
        exit 1
    fi
    line=$(grep -E "^${key}=" "$file" | tail -n 1 || true)
    if [[ -z "$line" ]]; then
        echo "Plugin lock ${file} is missing ${key}" >&2
        exit 1
    fi
    val=${line#*=}
    if [[ "$val" == \"*\" && "$val" == *\" ]]; then
        val=${val#\"}
        val=${val%\"}
    fi
    printf '%s\n' "$val"
}

# plugin.yml from a jar. python3 or unzip must be installed.
plugin_yml_text() {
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

# One top-level field from plugin.yml, with quotes and surrounding space removed.
# Read the whole file first. A grep -q pipeline under pipefail dies with
# SIGPIPE (141) once grep has the one line it needs.
plugin_yml_field() {
    local jar="$1"
    local field="$2"
    local text line
    text=$(plugin_yml_text "$jar")
    line=$(printf '%s\n' "$text" | grep -E "^${field}:" | head -n 1 || true)
    line=${line#*:}
    # shellcheck disable=SC2001 # strip quotes and whitespace from one field
    printf '%s\n' "$line" | sed "s/[[:space:]'\"]//g"
}
