# Multi-stage PaperMC image. The base is pinned by digest so a moved tag
# cannot change what CI and production build. The downloader and the runtime
# use eclipse-temurin:25-jre-alpine. RPEngine is built on eclipse-temurin:21-jdk:
# its Gradle 8.10.2 wrapper does not run on Java 25, and its compile toolchain
# is Java 21. RPE Paintball is built on eclipse-temurin:25-jdk (Ubuntu), the
# same JDK 25 CI uses. Foojay provisions Paintball's Java 21 compile toolchain
# from a glibc JDK, which the Alpine image cannot run.

# Stage 1: Download and prepare Paper
FROM eclipse-temurin:25-jre-alpine@sha256:69c2a26e9894016e274c880fa542956d005b3755f84db765145185e87405bd89 AS downloader

LABEL description="Custom PaperMC Minecraft Server - Builder Stage"

# Install utilities for download
RUN apk add --no-cache \
    bash \
    curl \
    jq

WORKDIR /download

# Download Paper directly with error handling
# Pin the newest audited Paper 26.3 build. Build 277 (2026-12-12) is that
# build. Do not select 271 or 272: 271 (f03aa8b) regressed default disconnect
# leave messages and 273 (f9a9898) fixes it. See docs/paper-26.4-prep.md.
ARG MC_VERSION=26.3
ARG PAPER_BUILD=277
RUN set -e && \
    API_URL="https://fill.papermc.io/v3" && \
    API_ORIGIN="https://fill.papermc.io" && \
    USER_AGENT="minecraft-server-container/1.0 (https://github.com/KevinTCoughlin/minecraft-server)" && \
    echo "Fetching PaperMC ${MC_VERSION} build ${PAPER_BUILD}..." && \
    BUILDS_JSON=$(curl -fsSL --retry 3 --retry-all-errors -H "User-Agent: ${USER_AGENT}" \
        "${API_URL}/projects/paper/versions/${MC_VERSION}/builds") && \
    BUILD_INFO=$(echo "$BUILDS_JSON" | jq -cr --argjson build "$PAPER_BUILD" \
        'map(select(.id == $build and .downloads["server:default"] != null)) | first // empty') && \
    LATEST_BUILD=$(echo "$BUILD_INFO" | jq -r '.id') && \
    if [ -z "$BUILD_INFO" ] || [ -z "$LATEST_BUILD" ] || [ "$LATEST_BUILD" = "null" ]; then \
        echo "Error: Could not find Paper ${MC_VERSION} build ${PAPER_BUILD}"; \
        exit 1; \
    fi && \
    echo "Selected build: ${LATEST_BUILD}" && \
    DOWNLOAD_URL=$(echo "$BUILD_INFO" | jq -r '.downloads["server:default"].url') && \
    DOWNLOAD_SHA256=$(echo "$BUILD_INFO" | jq -r '.downloads["server:default"].checksums.sha256') && \
    if [ -z "$DOWNLOAD_URL" ] || [ "$DOWNLOAD_URL" = "null" ] || \
       [ -z "$DOWNLOAD_SHA256" ] || [ "$DOWNLOAD_SHA256" = "null" ]; then \
        echo "Error: Could not determine download metadata"; \
        exit 1; \
    fi && \
    case "$DOWNLOAD_URL" in http://*|https://*) ;; *) DOWNLOAD_URL="${API_ORIGIN}${DOWNLOAD_URL}" ;; esac && \
    echo "Downloading Paper..." && \
    curl -fsSL --retry 3 --retry-all-errors -H "User-Agent: ${USER_AGENT}" \
        -o /download/paper.jar "$DOWNLOAD_URL" && \
    if [ ! -s /download/paper.jar ] || \
       ! echo "${DOWNLOAD_SHA256}  /download/paper.jar" | sha256sum -c -; then \
        echo "Error: Downloaded file failed checksum validation"; \
        exit 1; \
    fi && \
    echo "Download complete: $(du -h /download/paper.jar | cut -f1)"

# Stage 2: RPEngine shadow jar from the pinned fork commit. Gradle 8.10.2
# runs on this stage's JDK 21. The jar is RPEngine-<version>.jar. This stage
# does not copy plugin data directories.
FROM eclipse-temurin:21-jdk@sha256:a23dfdaf46f0fed2a5332565fe504fc02cfe0149ca68f6a58722ab96020cf68d AS rp-engine

RUN apt-get update \
    && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
        bash \
        ca-certificates \
        curl \
        findutils \
        git \
        unzip \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /src
COPY docker/bundled-plugins.lock /src/docker/bundled-plugins.lock
COPY scripts/bundled-plugins-lib.sh /src/scripts/bundled-plugins-lib.sh
COPY scripts/fetch-bundled-plugins.sh /src/scripts/fetch-bundled-plugins.sh
COPY scripts/gradle-retry.sh /src/scripts/gradle-retry.sh

RUN chmod 755 /src/scripts/fetch-bundled-plugins.sh /src/scripts/bundled-plugins-lib.sh /src/scripts/gradle-retry.sh && \
    GRADLE_USER_HOME=/tmp/gradle /src/scripts/fetch-bundled-plugins.sh --out /bundled --only engine && \
    rm -rf /tmp/gradle

# Stage 3: RPE Paintball built from the pinned fork commit, compiled against
# the RPEngine jar from the previous stage. Pins live in
# docker/bundled-plugins.lock. Gradle 9.9.4 runs on this stage's JDK 25.
# This stage does not copy plugin data directories.
FROM eclipse-temurin:25-jdk@sha256:a3004be8af9de358fb952d3535a3c3475d16d32430b9dff29f91a6fb8f9c8677 AS bundled-plugins

RUN apt-get update \
    && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
        bash \
        ca-certificates \
        curl \
        findutils \
        git \
        unzip \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /src
COPY docker/bundled-plugins.lock /src/docker/bundled-plugins.lock
COPY scripts/bundled-plugins-lib.sh /src/scripts/bundled-plugins-lib.sh
COPY scripts/fetch-bundled-plugins.sh /src/scripts/fetch-bundled-plugins.sh
COPY scripts/gradle-retry.sh /src/scripts/gradle-retry.sh
COPY --from=rp-engine /bundled/RPEngine-*.jar /engine/

RUN chmod 755 /src/scripts/fetch-bundled-plugins.sh /src/scripts/bundled-plugins-lib.sh /src/scripts/gradle-retry.sh && \
    engine="$(find /engine -maxdepth 1 -type f -name 'RPEngine-*.jar' -print -quit)" && \
    test -n "$engine" && test -f "$engine" && \
    GRADLE_USER_HOME=/tmp/gradle ENGINE_JAR="$engine" \
        /src/scripts/fetch-bundled-plugins.sh --out /bundled --only paintball && \
    cp -f "$engine" /bundled/ && \
    rm -rf /tmp/gradle

# Stage 4: Runtime
FROM eclipse-temurin:25-jre-alpine@sha256:69c2a26e9894016e274c880fa542956d005b3755f84db765145185e87405bd89 AS runtime

LABEL org.opencontainers.image.authors="KevinTCoughlin"
LABEL org.opencontainers.image.source="https://github.com/KevinTCoughlin/minecraft-server"
LABEL org.opencontainers.image.description="PaperMC server built on Eclipse Foundation's OpenJDK"
LABEL org.opencontainers.image.licenses="MIT"

# Security: non-root user. Home is the writable data dir so Java does not
# need to create files under a read-only root.
RUN addgroup -g 1000 -S minecraft && \
    adduser -u 1000 -S -h /data -G minecraft minecraft

# Runtime utilities. curl and jq are only needed to download Paper.
# `apk upgrade` pulls Alpine security fixes the Temurin base image has not
# picked up yet (e.g. libexpat 2.10.0-r0 for CVE-2026-113351/117610/118370).
# CI sets a per-attempt cache key to reload Alpine's package indexes while
# leaving the earlier build stages cached.
ARG ALPINE_PACKAGE_REFRESH=local
# CVE-2026-124709 is openssl 3.5.9-r1 (QUIC stream state is never freed);
# 3.5.9-r2 fixes it. busybox-extras provides nc for the healthcheck. tini
# forwards SIGTERM to the entrypoint, which turns it into the console "stop".
RUN set -e && \
    apk upgrade --no-cache && \
    apk add --no-cache \
    bash \
    tzdata \
    tini \
    busybox-extras && \
    libssl="$(apk list -I libssl3)" && \
    case "$libssl" in \
        *libssl3-3.5.9-r0[[:space:]]*|*libssl3-3.5.9-r1[[:space:]]*) \
            echo "libssl3 is still vulnerable to CVE-2026-124709: ${libssl}" >&2; \
            exit 1 ;; \
    esac && \
    rm -rf /var/cache/apk/*

# MEMORY is the simple knob (2G, 4G, auto, 75%). Unset is auto: a memory
# limit uses MAX_RAM_PERCENTAGE, and no limit uses a safe default heap.
# -XX:+UseCompactObjectHeaders stays off. jvm-opts.sh adds that flag only
# when COMPACT_OBJECT_HEADERS is set, and this image does not set it. Leave
# the flag off until it has been measured on a copy of a real world.
ENV TZ=UTC \
    GC_TYPE=g1gc \
    MEMORY_MODE=container \
    MAX_RAM_PERCENTAGE=75.0 \
    HEAP_DUMP_PATH=/data/dumps

# Immutable server files live outside /data so a volume mounted there does
# not hide the jar. Plugin jars in server/plugins (for example after
# `./gradlew deployToServer`) and the bundled third-party jars are copied
# into the data volume's plugins directory on startup. DISABLED_PLUGINS
# skips named baked jars and moves a previously copied copy aside. Config
# files and plugin data directories already on the volume are not replaced.
RUN mkdir -p /opt/minecraft/defaults/config /opt/minecraft/plugins /data && \
    chown -R minecraft:minecraft /opt/minecraft /data

COPY --from=downloader --chown=minecraft:minecraft /download/paper.jar /opt/minecraft/paper.jar
COPY --chown=minecraft:minecraft scripts/jvm-opts.sh /opt/minecraft/jvm-opts.sh
COPY --chown=minecraft:minecraft scripts/disabled-plugins.sh /opt/minecraft/disabled-plugins.sh
COPY --chown=minecraft:minecraft docker/entrypoint.sh /opt/minecraft/entrypoint.sh
COPY --chown=minecraft:minecraft server/server.properties /opt/minecraft/defaults/
COPY --chown=minecraft:minecraft server/bukkit.yml /opt/minecraft/defaults/
COPY --chown=minecraft:minecraft server/spigot.yml /opt/minecraft/defaults/
COPY --chown=minecraft:minecraft server/config/ /opt/minecraft/defaults/config/
COPY --chown=minecraft:minecraft server/plugins/ /opt/minecraft/plugins/
COPY --from=bundled-plugins --chown=minecraft:minecraft /bundled/*.jar /opt/minecraft/plugins/
COPY --from=bundled-plugins --chown=minecraft:minecraft /bundled/.bundled-replace /opt/minecraft/plugins/.bundled-replace

RUN chmod 755 /opt/minecraft/entrypoint.sh /opt/minecraft/jvm-opts.sh && \
    chown -R minecraft:minecraft /opt/minecraft /data

WORKDIR /data

USER minecraft

EXPOSE 25565/tcp 25565/udp 19132/udp

# TCP connect, not ICMP, so the check works with every capability dropped.
HEALTHCHECK --interval=15s --timeout=5s --start-period=120s --retries=3 \
    CMD nc -z 127.0.0.1 25565 || exit 1

STOPSIGNAL SIGTERM
ENTRYPOINT ["/sbin/tini", "--", "/opt/minecraft/entrypoint.sh"]
