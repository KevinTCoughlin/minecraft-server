# PaperMC Minecraft Server

[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
[![CI](https://github.com/KevinTCoughlin/minecraft-server/actions/workflows/ci.yml/badge.svg)](https://github.com/KevinTCoughlin/minecraft-server/actions/workflows/ci.yml)
[![CodeQL](https://github.com/KevinTCoughlin/minecraft-server/actions/workflows/codeql.yml/badge.svg)](https://github.com/KevinTCoughlin/minecraft-server/actions/workflows/codeql.yml)
[![Docker](https://github.com/KevinTCoughlin/minecraft-server/actions/workflows/docker.yml/badge.svg)](https://github.com/KevinTCoughlin/minecraft-server/actions/workflows/docker.yml)
[![GitHub Sponsors](https://img.shields.io/github/sponsors/KevinTCoughlin)](https://github.com/sponsors/KevinTCoughlin)

A config-driven PaperMC server setup with Kotlin/Java plugin development capability, manageable via shell scripts and Docker. **Built on Eclipse Temurin (Eclipse Foundation's OpenJDK) with experimental JVM optimizations and Minecraft datapacks for enhanced performance and gameplay.**

## Features

✨ **Modern DevOps**
- Automated CI/CD with GitHub Actions
- Security scanning with CodeQL and Trivy
- Dependency management with Dependabot
- Docker container builds with SBOM generation
- Automated unit-test reporting

🚀 **Eclipse Foundation & Microsoft OpenJDK**
- Built on Eclipse Temurin (Eclipse Foundation's distribution)
- Java 25 with advanced JVM optimizations
- Aikar's flags for optimal Minecraft performance
- Full support for Microsoft-adopted OpenJDK runtimes

⚡ **Experimental Features Enabled**
- Advanced JVM optimizations with experimental VM options
- Bundle datapack for improved inventory management
- See [Experimental Features Guide](docs/experimental-features.md) for details

## Prerequisites

This release requires **Java 25** and **Paper 26.3**. Java 21 and Minecraft 1.21.x users should stay on the previous release.

- **Java 25** (Eclipse Temurin). Paper 26.3 does not start on Java 21.
- **Gradle 9.9.4** via the wrapper (`./gradlew`). Gradle 8 cannot run on Java 25.
- **Docker & Docker Compose** (optional, for containerized deployment)
- **Minecraft Java Edition** client (to connect)

## Quick Start

```bash
git clone https://github.com/KevinTCoughlin/minecraft-server.git
cd minecraft-server
./setup.sh           # one-click setup
./scripts/start.sh   # start server
# Connect to localhost:25565
```

Requires Java 25 and Paper 26.3 (`brew install --cask temurin@25`). Java 21 / 1.21.x servers should stay on the previous release.

The management scripts support the Bash and BSD userland included with macOS;
`update-paper.sh` uses macOS `shasum` when GNU `sha256sum` is unavailable.

### Manual Setup

```bash
./scripts/update-paper.sh   # download PaperMC
./scripts/start.sh          # start server
./scripts/stop.sh           # graceful stop
```

### Containers (just)

```bash
just image   # build docker/Dockerfile (Apple `container` on macOS, podman elsewhere)
just run     # start detached; the world is on a named volume
just logs    # follow logs
just stop
```

See [docker/README.md](docker/README.md#apple-container-macos) for ports, RCON, volumes and overrides.

### Docker Compose

```bash
cd docker
docker-compose up -d

# View logs
docker-compose logs -f

# Stop
docker-compose down
```

## VPS host hardening

A Debian 13 VPS is brought up to the mc-dev base hardening with [`ops/bootstrap-host.sh`](ops/README.md): the nftables, fail2ban, and unattended-upgrades packages, daily upgrades that do not reboot the host, an sshd jail whose bans grow for repeat offenders, an SSH drop-in that does not change login methods, sysctl, and a default-drop firewall for SSH, Minecraft Java, and Bedrock. The firewall step arms a five-minute revert timer before it loads the rules. Podman and the Quadlet deploy are not part of this script. RCON passwords stay in a host env file and are not in git.

The rootless Podman units, backup and update timers, and dev/dad world swap are in [`deploy/`](deploy/README.md). Copy that tree to `~mc/deploy` on the host. The Bedrock Dedicated Server sidecar (`minecraft-bedrock`, NetherNet on `19133`) is in that same tree; pack install and RAM notes are in [`docs/bedrock-dedicated.md`](docs/bedrock-dedicated.md). Off-box copies of the dev backups are [`ops/offsite`](ops/offsite/README.md), which replaces the older R2-only uploader.

```bash
sudo ops/bootstrap-host.sh --dry-run
sudo ops/bootstrap-host.sh
```

## Project Structure

```
minecraft-server/
├── server/                    # Server runtime
│   ├── paper.jar             # PaperMC JAR (gitignored)
│   ├── server.properties     # Server configuration
│   ├── config/               # Paper global and world-default settings
│   ├── bukkit.yml            # Bukkit configuration
│   ├── spigot.yml            # Spigot configuration
│   └── plugins/              # Compiled plugins
├── plugins/                   # Plugin source code
│   ├── blackjack-plugin/     # Blackjack minigame (LiteCommands)
│   ├── example-plugin/       # Sample Kotlin plugin
│   ├── fart-plugin/          # /fart sound effect
│   ├── paintball-autojoin-plugin/ # Login auto-join for an RPE Paintball arena
│   └── arena-announcer-plugin/   # Arena callouts for Java and Bedrock, no RPEngine
├── ops/                       # Debian VPS host bootstrap, idle reboot, offsite backups
├── deploy/                    # Rootless Podman Quadlet, user timers, world swap, Bedrock sidecar
├── scripts/                   # Management scripts
├── docker/                    # Docker configuration
│   └── bundled-plugins.lock  # Pinned RPEngine and RPE Paintball commits
├── docs/                      # Documentation
├── build.gradle.kts          # Root Gradle config
└── settings.gradle.kts       # Multi-project setup
```

## Scripts

| Script | Description |
|--------|-------------|
| `start.sh` | Start server with optimized JVM flags (Aikar's flags + experimental features) |
| `stop.sh` | Graceful shutdown via RCON |
| `update-paper.sh` | Download/update to the latest stable PaperMC build of the tracked version |
| `backup.sh` | Archive world folders with timestamp |
| `deploy.sh` | Rsync to remote host |
| `measure-compact-headers.sh` | Compare heap, GC pauses, and TPS with compact object headers on a copy of a world |

### JVM Experimental Features

This server uses optimized JVM flags including experimental features for maximum performance:
- **G1 Garbage Collector** with advanced tuning
- **Experimental VM Options** enabled for cutting-edge optimizations
- **Aikar's Flags** - Industry-standard Minecraft server JVM configuration

**📖 See [Experimental Features Guide](docs/experimental-features.md) for complete details, configuration options, and troubleshooting.**

`-XX:+UseCompactObjectHeaders` is an optional JDK 25 experiment. It stays off in `scripts/jvm-opts.sh`, the custom image, and `docker/docker-compose.yml` until it has been measured on a copy of a real world. `COMPACT_OBJECT_HEADERS=true` is only the host and custom-image opt-in. Compare it with [the measurement harness](docs/compact-object-headers.md) before using that opt-in on a server anyone plays.

### Minecraft Experimental Features

Experimental Minecraft features are enabled via datapacks:
- **Bundle** datapack - Enables bundle items for inventory management
- Configured in `server.properties` via `initial-enabled-packs=vanilla,bundle`
- ⚠️ **Warning**: Experimental features may change between updates. Always backup worlds!

**📖 See [Experimental Features Guide](docs/experimental-features.md) for usage instructions and how to enable additional features.**

### Environment Variables

```bash
# start.sh and the container image
MEMORY=auto         # auto, a size (2G, 4G, 512M), or a percent of the container limit (75%)
MIN_RAM=2G          # Fixed heap when MEMORY is unset (host start)
MAX_RAM=4G          # Fixed heap when MEMORY is unset (host start)
MAX_RAM_PERCENTAGE=75.0  # Heap share of the container limit when MEMORY is unset

# update-paper.sh
MC_VERSION=26.3  # Minecraft version (defaults to server/.paper-version)
ALLOW_UNSTABLE=false  # true accepts an ALPHA or BETA build when a version has no STABLE build

# stop.sh
RCON_HOST=localhost
RCON_PORT=25575
RCON_PASSWORD=...   # Optional; RCON is disabled by default

# backup.sh
BACKUP_DIR=./backups
MAX_BACKUPS=10

# deploy.sh
DEPLOY_HOST=your-server.com
DEPLOY_USER=minecraft
DEPLOY_PATH=~/minecraft-server
DEPLOY_PORT=22

# scripts/jvm-opts.sh — off unless set to true
COMPACT_OBJECT_HEADERS=true

# Custom image entrypoint (docker/entrypoint.sh). Comma or space separated.
# A plugin name or a jar basename, case-insensitive: blackjack, BlackjackPlugin,
# blackjack-plugin-1.0.0.jar, RPEngine, RPE-paintball, ArenaAnnouncer.
# Skips copying those baked jars and moves a previously copied copy to
# plugins/.disabled/. Jars the image does not bundle are left in place.
# A name that matches nothing is logged and the container still starts.
# BUNDLED_PLUGINS=0 only changes tests/paper-plugin-boot.sh (it leaves RPEngine
# and RPE Paintball out of that boot). The image still copies every baked jar
# unless this list names it.
DISABLED_PLUGINS=blackjack

# measure-compact-headers.sh
WARMUP_SECONDS=120
SOAK_SECONDS=180
```

## How much memory?

`MEMORY` is the one knob: `2G`, `4G`, `auto`, or `75%`. A container limit is still the better way to size the server. With a limit, the heap stays a percentage of that limit (75% unless you set another percentage), so the rest can hold metaspace, threads, and native memory. With no limit, the server does not refuse to start and does not take a percentage of the whole machine. It picks a safe heap, about 25% of host memory, rounded to the nearest 256M and kept between 1G and 4G, or a fixed 2G if host memory cannot be read, and it prints the `docker run -m` and Compose settings below.

These are general starting points for the **container limit** (`docker run -m` or Compose `deploy.resources.limits.memory`), not benchmarks. This repository has not measured them on a production world. View distance moves the numbers as much as player count does.

| Players | Vanilla | Small | Modded |
|---------|---------|-------|--------|
| 1–5 | 2G | 2G | 4G |
| 6–20 | 4G | 4G–6G | 6G–8G |
| More than 20 | 6G and up | 6G–8G | 8G and up |

- **Vanilla** is one world and few plugins. A handful of players keep a modest set of chunks loaded, so 2G is enough to boot and play.
- **Small** is a compact world or a light plugin set, such as the parkour maps in this repo. Extra worlds and plugins sit on top of the same heap, so a busier small server wants the same limit as vanilla or one step higher.
- **Modded** means a modpack or many plugins. Those load more classes and keep more of the world in memory, so start higher and raise the limit if the server pauses or restarts on an out-of-memory error.
- A 4G limit is about a 3G heap plus the rest for the JVM. That is why the limit is larger than the heap you want.

```bash
docker run -m 4g …
```

```yaml
deploy:
  resources:
    limits:
      memory: 4G
```

For a before-and-after check of heap use, pauses, and TPS on a copy of a real world, follow [minecraft-server#129](https://github.com/KevinTCoughlin/minecraft-server/issues/129).

## Plugin Development

### Available Plugins

#### Blackjack Plugin
A fully-featured Blackjack minigame with:
- Chat-based gameplay
- Player statistics tracking
- Configurable house rules
- Modern command framework using [LiteCommands](https://github.com/Rollczi/LiteCommands)

**Commands**: `/bj [start|hit|stand|double|split|surrender|insurance|stats|rules]`

See [docs/litecommands-refactor.md](docs/litecommands-refactor.md) for implementation details.

#### Example Plugin
A simple example plugin demonstrating basic Bukkit/Paper API usage.

#### Fart Plugin
A fun plugin that adds a `/fart` command:
- Plays a humorous sound effect using Minecraft's built-in sounds
- Broadcasts to nearby players
- Available to all players by default

**Commands**: `/fart`

See [plugins/fart-plugin/README.md](plugins/fart-plugin/README.md) for details.

#### RPEngine and RPE Paintball
The image builds [RPEngine](https://github.com/KevinTCoughlin/rp-engine) from commit `4b3c1ca` (version 0.3.8) and [RPE Paintball](https://github.com/KevinTCoughlin/rpe-paintball) from commit `5eb1d0d`. `4b3c1ca` is main of Kevin's fork of resourcepack-ai/rp-engine, one commit after `2d07dfc`, which stops DialogDatapack from deleting the dialog files it just wrote. RPEngine's Gradle 8.10.2 wrapper and Java 21 toolchain run on a JDK 21 image stage, because Gradle 8.10 does not run on Java 25. Paintball is 0.5.2 plus the Paper 26.3 firing fix and the game event API, its Gradle 9.9.4 wrapper runs on JDK 25, and it compiles against the RPEngine jar just built. Pins are in [`docker/bundled-plugins.lock`](docker/bundled-plugins.lock). On startup the entrypoint copies those jars into the data volume's `plugins/` directory as `RPEngine-<version>.jar` and `RPE-paintball-<version>.jar`, and removes an older jar of the same plugin. Config files and arena files already on the volume are left in place. `DISABLED_PLUGINS` skips named baked jars and moves a previously copied copy to `plugins/.disabled/`. See [Environment Variables](#environment-variables).

#### PaintballAutoJoin
On login, waits for Geyser and RP Engine, runs `/pb join <arena>` as the player, then `/pb start <arena>` when auto-start is on. After a match returns players to the lobby, auto-restart waits `restart-delay-ticks` and starts the next round while at least one person is still there. `/pb leave` and `/mv tp` are not overridden. RPE Paintball and Multiverse-Core are soft dependencies. The enable log names RPEngine and RPE Paintball when they are already installed.

**Commands**: `/pbaj reload`

See [plugins/paintball-autojoin-plugin/README.md](plugins/paintball-autojoin-plugin/README.md) for config and permissions.

#### ArenaAnnouncer
Plays arena callouts for paintball, an allowlisted PvP world, Garrote, or any plugin that calls `AnnouncerAPI.trigger`. Vanilla sounds work with no resource pack. Source, UT, Quake, and other named packs share one Java zip and one Bedrock mcpack, so `/announcer pack` switches clips without a reconnect. RPE Paintball and Geyser are soft dependencies. The plugin does not use RPEngine.

**Commands**: `/announcer mute`, `/announcer pack <name>`, `/announcer test <cue>`, `/announcer reload`, `/announce <cue>`

See [plugins/arena-announcer-plugin/README.md](plugins/arena-announcer-plugin/README.md) for cues, packs, and permissions.

### Building Plugins

```bash
# Build the blackjack plugin
./gradlew :plugins:blackjack-plugin:build

# Build and copy to server/plugins/
./gradlew :plugins:blackjack-plugin:deployToServer

# Build the example plugin
./gradlew :plugins:example-plugin:build

# Build and copy to server/plugins/
./gradlew :plugins:example-plugin:deployToServer

# Build the fart plugin
./gradlew :plugins:fart-plugin:build

# Build and copy to server/plugins/
./gradlew :plugins:fart-plugin:deployToServer

# Build the paintball auto-join plugin
./gradlew :plugins:paintball-autojoin-plugin:build

# Build and copy to server/plugins/
./gradlew :plugins:paintball-autojoin-plugin:deployToServer

# Build the arena announcer
./gradlew :plugins:arena-announcer-plugin:build

# Build and copy to server/plugins/
./gradlew :plugins:arena-announcer-plugin:deployToServer

# Build Java and Bedrock sound packs from packs/<name>/*.ogg
./gradlew :plugins:arena-announcer-plugin:buildSoundPacks
```

### Creating a New Plugin

1. Create a new directory under `plugins/`:
   ```bash
   mkdir -p plugins/my-plugin/src/main/kotlin/com/example/myplugin
   ```

2. Add to `settings.gradle.kts`:
   ```kotlin
   include("plugins:my-plugin")
   ```

3. Create `plugins/my-plugin/build.gradle.kts` (copy from example-plugin)

4. Create your main plugin class extending `JavaPlugin`

5. Create `src/main/resources/plugin.yml` with plugin metadata

### Plugin Structure

```kotlin
// Main plugin class
class MyPlugin : JavaPlugin() {
    override fun onEnable() {
        saveDefaultConfig()
        // Register commands and listeners
    }

    override fun onDisable() {
        // Cleanup
    }
}
```

### Paper API Resources

- [Paper API Documentation](https://docs.papermc.io/paper)
- [Paper API Javadocs](https://jd.papermc.io/paper/26.3/)
- [Paper Development Guide](https://docs.papermc.io/paper/dev)

## Server Configuration

### Important Files

- **server.properties**: Core Minecraft server settings
- **config/paper-global.yml**: PaperMC global configuration
- **config/paper-world-defaults.yml**: Default world settings
- **bukkit.yml**: Bukkit-level settings
- **spigot.yml**: Spigot performance tuning

Paper 26.3 build 278 is the pinned server and plugin API. What that build changes, which plugins were checked, and what to retest before a future 26.4 move are in [Paper 26.4 prep](docs/paper-26.4-prep.md).

### Optional RCON (Disabled by Default)

1. Enable RCON and set a strong unique password in `server/server.properties`:
   ```properties
   rcon.password=your-secure-password
   ```

2. Restrict port 25575 to trusted hosts and set the script environment variable:
   ```bash
   export RCON_PASSWORD=your-secure-password
   ```

## Deployment

### To Remote Host

1. Create `.env` file:
   ```bash
   DEPLOY_HOST=your-server.com
   DEPLOY_USER=minecraft
   DEPLOY_PATH=minecraft-server
   ```

2. Run deploy script:
   ```bash
   ./scripts/deploy.sh
   ```

3. On remote host:
   ```bash
   cd ~/minecraft-server
   ./scripts/update-paper.sh
   ./scripts/start.sh
   ```

### Using Docker in Production

```bash
# On remote host
cd docker
docker-compose up -d
```

## Uptime alerts

`.github/workflows/server-health.yml` checks the dev server every 15 minutes from GitHub-hosted runners. Java Edition must answer a server-list status handshake on TCP `25565` (`enable-status=true`, the default in `server/server.properties`). Bedrock/Geyser on NetherNet must accept TCP `19132` and answer HTTP with any status (built-in signaling; a 404 counts). A RakNet unconnected ping on UDP `19132` is the fallback and also counts as up. A port is reported down only after a retry, so one lost packet does not open an issue.

The check opens one issue titled "Server down", comments when the set of down ports changes (and at most every 6 hours while it stays down), and comments and closes that issue when both ports answer again.

Set the repository variable `MC_HEALTH_HOST` to the server's public hostname or IPv4 address (Settings > Secrets and variables > Actions > Variables). A secret of the same name is used when the variable is empty. The issue text includes that address. Until one of them is set, the workflow prints a notice and skips, and it does not open an issue.

Optional variables `MC_HEALTH_JAVA_PORT` (default `25565`) and `MC_HEALTH_BEDROCK_PORT` (default `19132`) override the ports. `MC_HEALTH_BEDROCK_MODE` is `nethernet` (default), `raknet`, or `either`. `nethernet` probes NetherNet HTTP signaling and falls back to the RakNet ping. `raknet` sends only that ping. `either` counts the port up when either one answers.

## Backups

```bash
# Create backup
./scripts/backup.sh

# Backups are stored in ./backups/ by default
# Format: minecraft-backup-YYYYMMDD-HHMMSS.tar.gz
```

## Troubleshooting

### Server won't start

1. Check Java version: `java -version` (requires 25+)
2. Check if port 25565 is available: `lsof -i :25565`
3. Check server logs: `tail -f server/logs/latest.log`

### Can't connect to server

1. Verify server is running
2. Check firewall rules
3. Verify `online-mode` setting matches your needs

### Plugin won't load

1. Check `plugins/example-plugin/build/libs/` for JAR
2. Verify plugin is in `server/plugins/`
3. Check server logs for errors

## Git Strategy

**Tracked:**
- Configuration files (server.properties, yml configs)
- Scripts
- Plugin source code
- Docker configuration

**Gitignored:**
- paper.jar and server binaries
- World folders (world/, world_nether/, world_the_end/)
- Player data, logs, cache
- ops.json, whitelist.json
- Build outputs

## Related Projects

- **[MC Dad Server](https://github.com/KevinTCoughlin/mc-dad-server)** ([landing page](https://kevintcoughlin.com/mc-dad-server/)) — One-binary Paper 26.3 installer and container image for busy parents, with Geyser + Floodgate Bedrock cross-play, Parkour maps, and playit.gg tunneling out of the box.
- **[DeathBan Pro](https://github.com/KevinTCoughlin/deathban-pro)** ([landing page](https://kevintcoughlin.com/deathban-pro/)) — Hardcore-style escalating temporary death bans, shared team life pools, PlaceholderAPI scoreboard placeholders, and Discord webhooks for Paper 26.3.

## License

MIT
