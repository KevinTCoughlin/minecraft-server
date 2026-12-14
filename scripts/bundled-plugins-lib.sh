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
