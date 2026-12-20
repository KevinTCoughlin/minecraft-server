#!/usr/bin/env bash
# Run a Gradle command, retrying transient dependency downloads.
#
#   scripts/gradle-retry.sh ./gradlew build --no-daemon
#
# Maven Central answers 429, and sometimes drops the connection, when several
# jobs resolve the same artifacts. Compile errors and test failures are not
# retried. A missing artifact (404 / "Could not find") is not retried either.
set -euo pipefail

# True when the Gradle log is a dependency-download blip rather than a
# compile or test failure. The whole log is the input; a compile error wins
# even if a resolver line is also present.
gradle_failure_is_transient() {
    local log="$1"
    # A compile task often fails because its classpath could not be
    # downloaded. That is transient. A compiler diagnostic or a failed test
    # is not, even when the same log also mentions a 429.
    if grep -E -q \
        'Compilation failed|Compilation error\. See log|Kotlin compilation error|^e: file://|There were failing tests|[0-9]+ tests? completed, [1-9][0-9]* failed' \
        "$log"; then
        return 1
    fi
    if grep -E -i -q \
        'checksum|verification failed|could not find |Received status code 404|Received status code 401|Received status code 403' \
        "$log"; then
        return 1
    fi
    grep -E -q \
        'Received status code (429|500|502|503|504)|Could not download |Could not GET |Could not HEAD |Read timed out|Connect timed out|connect timed out|Connection reset|Connection refused|SocketTimeoutException|NoHttpResponseException|UnknownHostException|Temporary failure in name resolution|unexpected end of stream|Remote host terminated the handshake|SSL peer shut down incorrectly|Failed to connect to |Repository .* is disabled due to earlier error' \
        "$log"
}

gradle_retry() {
    local attempt log
    if [[ $# -eq 0 ]]; then
        echo "gradle-retry: missing command" >&2
        return 2
    fi
    local launcher
    launcher="$1"
    shift
    log="$(mktemp)"
    for attempt in 1 2 3 4 5; do
        # -D flags are Gradle's repository retry knobs (max.tentatives, not
        # the old max.retries name). They apply to this repo and to the
        # forked plugin builds, which have their own gradle.properties.
        if "$launcher" \
            -Dorg.gradle.internal.repository.max.tentatives=5 \
            -Dorg.gradle.internal.repository.initial.backoff=1000 \
            "$@" \
            2>&1 | tee "$log"; then
            rm -f "$log"
            return 0
        fi
        if [[ "$attempt" -eq 5 ]] || ! gradle_failure_is_transient "$log"; then
            rm -f "$log"
            return 1
        fi
        echo "Transient dependency download failure (attempt ${attempt}). Waiting before retry." >&2
        sleep $((attempt * 60))
    done
    rm -f "$log"
    return 1
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    gradle_retry "$@"
fi
