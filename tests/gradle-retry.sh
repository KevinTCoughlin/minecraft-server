#!/usr/bin/env bash
# The Gradle retry helper waits out dependency-download blips and does not
# hide a compile error, a test failure, or a missing artifact.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck disable=SC1091 # helper lives in scripts/ and is shellchecked on its own
source "${ROOT_DIR}/scripts/gradle-retry.sh"

fail() {
    echo "FAIL: $*" >&2
    exit 1
}

assert_transient() {
    local name="$1"
    local body="$2"
    local log
    log="$(mktemp)"
    printf '%s\n' "$body" >"$log"
    if ! gradle_failure_is_transient "$log"; then
        rm -f "$log"
        fail "${name}: expected a retry"
    fi
    rm -f "$log"
}

assert_fatal() {
    local name="$1"
    local body="$2"
    local log
    log="$(mktemp)"
    printf '%s\n' "$body" >"$log"
    if gradle_failure_is_transient "$log"; then
        rm -f "$log"
        fail "${name}: must not be retried"
    fi
    rm -f "$log"
}

assert_transient "429" "$(cat <<'EOF'
* What went wrong:
A problem occurred configuring project ':buildSrc'.
> Could not resolve all artifacts for configuration 'classpath'.
   > Could not download error_prone_annotations-2.27.0.jar (com.google.errorprone:error_prone_annotations:2.27.0)
      > Could not get resource 'https://repo.maven.apache.org/maven2/com/google/errorprone/error_prone_annotations/2.27.0/error_prone_annotations-2.27.0.jar'.
         > Could not GET 'https://repo.maven.apache.org/maven2/com/google/errorprone/error_prone_annotations/2.27.0/error_prone_annotations-2.27.0.jar'.
            > Received status code 429 from server: Too Many Requests
EOF
)"

assert_transient "download during compile classpath" "$(cat <<'EOF'
Execution failed for task ':plugins:blackjack-plugin:compileKotlin'.
> Could not resolve all files for configuration ':plugins:blackjack-plugin:compileClasspath'.
   > Could not download error_prone_annotations-2.27.0.jar (com.google.errorprone:error_prone_annotations:2.27.0)
      > Could not GET 'https://repo.maven.apache.org/maven2/com/google/errorprone/error_prone_annotations/2.27.0/error_prone_annotations-2.27.0.jar'.
         > Received status code 429 from server: Too Many Requests
EOF
)"

# The task name contains "compile", but the failure is the download, not the
# compiler. Only a compiler diagnostic or ':compile…' task failure is fatal.
assert_transient "download without a status code" "$(cat <<'EOF'
> Could not download kotlin-stdlib-2.4.21.jar (org.jetbrains.kotlin:kotlin-stdlib:2.4.21)
   > Could not get resource 'https://repo.maven.apache.org/maven2/org/jetbrains/kotlin/kotlin-stdlib/2.4.21/kotlin-stdlib-2.4.21.jar'.
      > Could not GET 'https://repo.maven.apache.org/maven2/org/jetbrains/kotlin/kotlin-stdlib/2.4.21/kotlin-stdlib-2.4.21.jar'.
         > Read timed out
EOF
)"

assert_transient "502" "$(cat <<'EOF'
> Could not HEAD 'https://repo.maven.apache.org/maven2/com/google/guava/guava/33.7.2-jre/guava-33.7.2-jre.pom'.
   > Received status code 502 from server: Bad Gateway
EOF
)"

assert_transient "connection reset" "$(cat <<'EOF'
> Could not GET 'https://repo.maven.apache.org/maven2/org/jetbrains/kotlin/kotlin-stdlib/2.4.21/kotlin-stdlib-2.4.21.pom'.
   > Connection reset
EOF
)"

assert_fatal "kotlin compile" "$(cat <<'EOF'
> Compilation failed
e: file:///src/Main.kt:1:1 Unresolved reference
EOF
)"

assert_fatal "compile task" "$(cat <<'EOF'
Execution failed for task ':plugins:fart-plugin:compileKotlin'.
> Compilation error. See log for more details
EOF
)"

assert_fatal "single failed test plus 429" "$(cat <<'EOF'
Received status code 429 from server
1 test completed, 1 failed
EOF
)"

assert_fatal "tests" "$(cat <<'EOF'
There were failing tests. See the report at: build/reports/tests/test
EOF
)"

assert_fatal "missing artifact" "$(cat <<'EOF'
> Could not find com.example:missing:1.2.3.
  Required by:
      project :plugins:example-plugin
EOF
)"

assert_fatal "checksum" "$(cat <<'EOF'
> Could not download guava-33.7.2-jre.jar (com.google.guava:guava:33.7.2-jre)
   > Artifact verification failed
EOF
)"

# A compile error in the same log as a 429 is a real failure. Retrying it
# would hide the compiler.
assert_fatal "compile plus 429" "$(cat <<'EOF'
> Could not download error_prone_annotations-2.27.0.jar
   > Received status code 429 from server: Too Many Requests
Execution failed for task ':plugins:blackjack-plugin:compileKotlin'.
> Compilation failed
EOF
)"

bash -n "${ROOT_DIR}/scripts/gradle-retry.sh"
echo "Gradle retry classifier checks passed"
