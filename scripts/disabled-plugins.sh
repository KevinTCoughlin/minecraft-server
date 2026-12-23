#!/usr/bin/env bash
# Match DISABLED_PLUGINS tokens to jars the image bundles.
# Sourced by docker/entrypoint.sh and tests/paper-plugin-boot.sh.
#
# DISABLED_PLUGINS is a comma- or whitespace-separated list. Matching is
# case-insensitive. A token matches a jar when it equals any of these:
#   - the jar basename, with or without .jar
#   - that name with a trailing version removed (blackjack-plugin-1.0.0)
#   - that name with a trailing -plugin removed (blackjack, paintball-autojoin)
#   - the same strings with hyphens removed, so BlackjackPlugin matches
#     blackjack-plugin-1.0.0.jar and RPEPaintball matches RPE-paintball-0.5.2.jar
# When unzip can read plugin.yml, the Bukkit name: field is accepted too.
#
# BUNDLED_PLUGINS is not read here. The Paper boot test uses BUNDLED_PLUGINS=0
# to skip building RPEngine and RPE Paintball. The container entrypoint
# copies every baked jar unless this list names it.

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    echo "Source this file; it is not a command." >&2
    exit 2
fi

disabled_plugins_lower() {
    printf '%s' "$1" | tr '[:upper:]' '[:lower:]'
}

disabled_plugins_alnum() {
    disabled_plugins_lower "$1" | tr -cd '[:alnum:]'
}

# Basename without a trailing .jar, lowercased.
disabled_plugins_base() {
    local name
    name=$(disabled_plugins_lower "${1##*/}")
    name="${name%.jar}"
    printf '%s\n' "$name"
}

# Drop a trailing dotted version (-1.0.0, -0.5.2, -1.0.0-SNAPSHOT, -1.0.0-rc-1).
disabled_plugins_stem() {
    local base="$1"
    local cur="$base"
    local candidate suffix
    while true; do
        candidate="${cur%-[0-9]*}"
        if [[ "$candidate" == "$cur" ]]; then
            printf '%s\n' "$base"
            return 0
        fi
        suffix="${base#"$candidate"}"
        if [[ "$suffix" =~ ^-[0-9]+\.[0-9]+ ]]; then
            printf '%s\n' "$candidate"
            return 0
        fi
        cur="$candidate"
    done
}

disabled_plugins_tokens() {
    local raw token
    raw=$(printf '%s' "${DISABLED_PLUGINS:-}" | tr ',' ' ' | tr -s '[:space:]' '\n')
    while IFS= read -r token; do
        [[ -n "$token" ]] || continue
        printf '%s\n' "$token"
    done <<< "$raw"
}

# True when TOKEN names the jar file JAR (a path or a basename).
plugin_token_matches() {
    local token="$1"
    local jar="$2"
    local token_l token_a base stem short base_a stem_a short_a

    [[ -n "$token" && -n "$jar" ]] || return 1
    token_l=$(disabled_plugins_lower "$token")
    token_l="${token_l%.jar}"
    base=$(disabled_plugins_base "$jar")
    stem=$(disabled_plugins_stem "$base")
    short="${stem%-plugin}"

    if [[ "$token_l" == "$base" || "$token_l" == "$stem" || "$token_l" == "$short" ]]; then
        return 0
    fi

    # Hyphens ignored, so BlackjackPlugin and blackjack-plugin compare equal.
    # A token shorter than 3 characters is only an exact name match above.
    token_a=$(disabled_plugins_alnum "$token_l")
    if [[ ${#token_a} -ge 3 ]]; then
        base_a=$(disabled_plugins_alnum "$base")
        stem_a=$(disabled_plugins_alnum "$stem")
        short_a=$(disabled_plugins_alnum "$short")
        if [[ "$token_a" == "$base_a" || "$token_a" == "$stem_a" || "$token_a" == "$short_a" ]]; then
            return 0
        fi
    fi
    return 1
}

# Bukkit name from plugin.yml. Empty when the file is not a zip or unzip
# is not installed. Plain-text stand-ins in the shell tests take this path.
bundled_plugin_yml_name() {
    local jar="$1"
    local yml_text=""
    local line=""

    if [[ ! -f "$jar" || -L "$jar" ]]; then
        printf '\n'
        return 0
    fi
    if ! command -v unzip >/dev/null 2>&1; then
        printf '\n'
        return 0
    fi
    yml_text=$(unzip -p "$jar" plugin.yml 2>/dev/null || true)
    line=$(sed -n '/^name:[[:space:]]*/{s///;p;q;}' <<<"$yml_text" || true)
    line=${line%%$'\r'}
    line=${line%"${line##*[![:space:]]}"}
    if [[ "$line" == \"*\" && ${#line} -ge 2 ]]; then
        line=${line#\"}
        line=${line%\"}
    elif [[ "$line" == \'*\' && ${#line} -ge 2 ]]; then
        line=${line#\'}
        line=${line%\'}
    fi
    line=${line#"${line%%[![:space:]]*}"}
    line=${line%"${line##*[![:space:]]}"}
    printf '%s\n' "$line"
}

# True when TOKEN names this jar, including its plugin.yml name.
plugin_jar_matches_token() {
    local token="$1"
    local jar="$2"
    local yml

    if plugin_token_matches "$token" "${jar##*/}"; then
        return 0
    fi
    yml=$(bundled_plugin_yml_name "$jar")
    [[ -n "$yml" ]] || return 1
    plugin_token_matches "$token" "${yml}.jar"
}

# True when DISABLED_PLUGINS names this bundled jar.
plugin_jar_disabled() {
    local jar="$1"
    local token

    [[ -n "${DISABLED_PLUGINS:-}" ]] || return 1
    while IFS= read -r token; do
        [[ -n "$token" ]] || continue
        if plugin_jar_matches_token "$token" "$jar"; then
            return 0
        fi
    done < <(disabled_plugins_tokens)
    return 1
}

# Warn for tokens that name none of the bundled jars passed as arguments.
# A warning does not fail the caller.
disabled_plugins_warn_unknown() {
    local token jar matched

    [[ -n "${DISABLED_PLUGINS:-}" ]] || return 0
    while IFS= read -r token; do
        [[ -n "$token" ]] || continue
        matched=0
        for jar in "$@"; do
            if plugin_jar_matches_token "$token" "$jar"; then
                matched=1
                break
            fi
        done
        if [[ "$matched" -eq 0 ]]; then
            echo "DISABLED_PLUGINS: no bundled plugin matches '${token}'" >&2
        fi
    done < <(disabled_plugins_tokens)
}
