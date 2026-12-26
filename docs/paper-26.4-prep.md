# Paper 26.3 build 278, and preparing for 26.4

This server runs **Paper 26.3 build 278** (published 2026-12-23T17:38:36Z, channel `STABLE`, SHA-256 `4f241ca112ac83c862ef6ccb06fa9b6f89a2e65a3ca20d0d3e0ab90815683a80`) on **Java 25**. The server jar is `paper-26.3-278.jar` at `https://fill-data.papermc.io/v1/objects/4f241ca112ac83c862ef6ccb06fa9b6f89a2e65a3ca20d0d3e0ab90815683a80/paper-26.3-278.jar`. Build 278 is the newest stable 26.3 build on 2026-12-24. Its commit is `3ea487e` ("Add sanity check before sending registries"). The same build also reduces log spam, skips snapshots for dropper and crafter item moves, sends oversized items without container or bundle contents instead of disconnecting the player, caches hashes of certain item components separately, applies move allowance more broadly, counts empty parts in component visitors, prevents raytraces from loading chunks, adds a raytrace sanity check, and disconnects async during login. Build 277 (2026-12-12, the previous pin) made map update rates independent of the number of copies seen by a player (#14534). Builds 274 and 275 were not published. Build 276 (2026-12-12T19:14:56Z) calls `BlockFadeEvent` for dirt path fading (#14543) and stops reverted block changes from leaking item drops. It includes the three fixes below, which landed in builds 228, 229, and 233. Build 258 (2026-11-22) added PlayerAdvancementCriterionRevokeEvent and PlayerAdvancementRevokeEvent (#14445) and does not touch damage, potions, or respawn. Build 273 (2026-12-01) fixed "default disconnect not showing leave message (#14530)". Paper now publishes 26.4 builds on channel `ALPHA` and 26.4.1 builds, the newest of which is `BETA`. This repository stays on 26.3 until the checklist in [Before switching to 26.4](#before-switching-to-264) is done.

Checked against `https://fill.papermc.io/v3/projects/paper/versions/26.3/builds/278` on 2026-12-24. The downloaded jar matches the SHA-256 above.

## Paper 26.4 status (2026-12-24)

Nothing in this repository defaults to 26.4. `server/.paper-version`, `docker/Dockerfile`, the Docker workflow, Compose, Gradle `paper-api`, and plugin.yml `api-version` are all on 26.3 build 278.

- **Paper marks 26.4 ALPHA and 26.4.1 BETA.** No 26.4 or 26.4.1 build is `STABLE`. The newest 26.4 build is still 71 (2026-12-16T12:39:46Z, commit `9e5b47f`, "Send supported plugin channels during configuration phase (#14507)"). Fill now also lists 26.4.1. The newest 26.4.1 build is 88 (2026-12-23T17:45:45Z, channel `BETA`, commit `9268682`, "Promote build channel to `beta`").
- **The world upgrade is irreversible.** The first 26.4 boot upgrades every world and rewrites the configs (below). A 26.3 jar still opens the upgraded world and saves it, so going back means restoring a backup taken before that boot, not swapping the jar.
- **Every Java player needs a 26.4 client.** A 26.3 client cannot join a 26.4 server unless ViaBackwards is installed.
- **Geyser 2.13.0 supports Java 26.4.1 (added 2026-12-26).** It [emulates a 26.4.1 client](https://geysermc.org/wiki/geyser/supported-versions/), so on this 26.3 server it needs ViaVersion. Stay on 2.12.2 build 1352 until Paper moves. 2.13.0 has not been boot-tested here. The Geyser notes below are from 2026-12-24, before that release.
- **Bedrock players cannot join a 26.4 server with Geyser 2.12.2.** Geyser 2.12.2 build 1352 (2026-12-23T20:10:24Z, commit `9cab184`, Spigot SHA-256 `8f680aa87cd4fb4e8f8369584e32709610b0351cda5d094d71ec9f05a0c77829`) is the newest build. Floodgate 2.2.5 build 143 (2026-12-16T15:09:22Z) is the newest Floodgate build. Build 1352 is still the Java 26.3 line. Build 1333 failed to enable on Paper 26.4 build 62, and builds 1334 through 1352 do not add Java 26.4. Build 1340 indicates Bedrock Edition 26.71 support (#7013). Build 1343 removes a leaky tag descriptor cache (#7019). Build 1344 fixes smithing and stonecutter recipes occasionally missing and duplicate netId for server-side recipes (#7008). Build 1345 fixes uiProfile and inputMode being swapped in BedrockData#of (#7041). Build 1346 ignores the entity pitch when placing billboarded text displays (#7030). Build 1347 aims item uses on blocks at the clicked point (#7046). Build 1348 fixes recipe re-sending (#6949). Build 1349 only overrides a custom elytra with the vanilla one for the session player (#7047). Build 1350 always sends the text color of text displays (#7031), keeps horizontal text displays turned by the entity's yaw (#7032), turns the translation of text displays with the entity (#7033), and hides or shows text displays with zero or flipped scales like Java (#7034). Build 1351 ends bold and italic where Java does in text displays (#7045). Build 1352 supports the new skin conversion endpoints of the new Global API (#7037). [Geyser#6982](https://github.com/GeyserMC/Geyser/pull/6982) closed unmerged on 2026-12-17. [Geyser#7018](https://github.com/GeyserMC/Geyser/pull/7018) is the open 26.4.1 work on `feature/26.4`. [Floodgate#694](https://github.com/GeyserMC/Floodgate/pull/694) merged on 2026-12-16 into Floodgate build 143, which has not been boot-tested here. See the plugin table below.

The build that was tested is **Paper 26.4 build 62**: published 2026-12-11T16:29:44Z, channel `ALPHA`, commit `ea3937e` ("Add config docs export and generate Paper configs with --initSettings"), SHA-256 `3d8c1dca473016be9adbb909be6554d2d5261bd0e00464e8270dddf84dc6fcd1`, 55680521 bytes. The jar is `paper-26.4-62.jar` at `https://fill-data.papermc.io/v1/objects/3d8c1dca473016be9adbb909be6554d2d5261bd0e00464e8270dddf84dc6fcd1/paper-26.4-62.jar`. Checked against `https://fill.papermc.io/v3/projects/paper/versions/26.4/builds` on 2026-12-11, again on 2026-12-12, again on 2026-12-13, again on 2026-12-15, again on 2026-12-22, and again on 2026-12-24. On 2026-12-24 that list still has 21 builds (50–68, 70, and 71; build 69 was not published), every one channel `ALPHA`, and the newest is build 71. Fill also lists 26.4.1 builds 72–88; build 88 is `BETA`. The downloaded build 62 jar matches the SHA-256 above. Its Gradle API is `io.papermc.paper:paper-api:26.4.build.62-alpha`.

The jar's `version.json`: Minecraft 26.4, world version 5136, protocol 778, data pack 129.0, resource pack 104.0, Java 25.

### The 26.4 compatibility check

`.github/workflows/paper-compat.yml` ("Paper 26.4 Compatibility (alpha)") runs when a pull request or a push to `main` touches the plugins, the Gradle build, `server/.paper-version`, or the bundled-plugin pin. It builds the first-party plugins as they ship, against the 26.3 API. It boots Paper 26.4 build 62 with those jars (`BUNDLED_PLUGINS=0`) and requires each of them to enable, `Done`, and a clean `stop`. Then it compiles and tests the first-party plugins against the 26.4 API. The bundled RPEngine build (0.3.8 from `KevinTCoughlin/rp-engine` `4b3c1ca`) is not in that directory: `behindProxy` still calls `Server.spigot().getConfig()`, which on 26.4 build 62 threw `NoSuchMethodError` for 0.3.6 and disabled the plugin. RPE Paintball then cannot see the engine, and ArenaAnnouncer's paintball hook hits a closed classloader. The 26.3 boot in CI is the check that those two jars enable.

It is a signal for an alpha line. It is not a required check, and the release and image workflows do not depend on it. A red run means a plugin change would not load on 26.4. That has to be fixed before the switch, not before the next 26.3 release.

The same check runs locally. The server it starts uses a new temporary directory, a loopback port, and no RCON.

```bash
./gradlew build
MC_VERSION=26.4 PAPER_BUILD=62 BUNDLED_PLUGINS=0 \
  PAPER_SHA256=3d8c1dca473016be9adbb909be6554d2d5261bd0e00464e8270dddf84dc6fcd1 \
  tests/paper-plugin-boot.sh

# Source compatibility with the 26.4 API. Without -PpaperApi the build is unchanged.
./gradlew check -PpaperApi=26.4.build.62-alpha
```

With no settings, `tests/paper-plugin-boot.sh` boots the build in `server/.paper-version`.

`DISABLED_PLUGINS` is a different switch. It tells the container entrypoint which baked jars to skip, and this alpha check does not set it, so every first-party plugin is still required to enable. `BUNDLED_PLUGINS=0` only leaves RPEngine and RPE Paintball out of the boot directory. Setting both still boots the first-party jars; a name that is not in that directory (such as `RPEngine` while `BUNDLED_PLUGINS=0`) is a warning and the boot continues. When `DISABLED_PLUGINS` names a jar that is in the boot, that plugin must not enable.

### Trying 26.4 on a copy

Each of these is an explicit choice, and none of them is a default. Use a copy of `/data`, never the live volume: the first 26.4 boot cannot be undone, 26.4 is alpha, players need a 26.4 client, and Geyser 2.12.2 build 1352 does not load on 26.4. Floodgate 2.2.5 build 143 includes the 26.4 update and has not been boot-tested here.

- **Image.** `MC_IMAGE=minecraft-server:paper-26.4-alpha just image --build-arg MC_VERSION=26.4 --build-arg PAPER_BUILD=62`. Use a tag the running server does not use.
- **Compose.** Set `VERSION: "26.4"` and `PAPER_BUILD: "62"` in a copy of `docker/docker-compose.yml`. In that copy also change `container_name`, the published ports, and the `minecraft-data` volume name, so it cannot touch the running server.
- **Host.** `SERVER_DIR=/path/to/copy ./scripts/update-paper.sh --version 26.4 --allow-unstable`.

`scripts/update-paper.sh` stays on the version in `.paper-version` and installs only `STABLE` builds. `--latest` skips a version that has no `STABLE` build, so on 2026-12-24 it resolves to 26.3. `--version 26.4` stops with an error. With `--allow-unstable` it takes the newest `ALPHA` build, which on 2026-12-24 is still 71. `--version 26.4.1 --allow-unstable` takes build 88, which is `BETA`. `--snapshot` asks for unstable builds and still takes them; on 2026-12-24 that resolves to 26.4.1.

## 26.4 build 62 boot test (scratch copy, not the live server)

Run on 2026-12-11 in throwaway `eclipse-temurin:25-jre` containers (memory 3 GB, a random loopback port, RCON off), with the repo's `server/` configs on a scratch directory. The live server, its volume, and RCON were not touched.

1. Paper 26.3 build 273 booted the tracked configs and generated a fresh `parkour-spiral` world, then stopped.
2. Paper 26.4 build 62 booted a copy of that directory with the `example`, `blackjack`, and `fart` jars built against `26.4.build.62-alpha`. All three loaded and enabled. `Done` in about 7 s, clean `stop`.
3. 26.4 booted again after `bukkit.yml` and `spigot.yml` were put back from the repo (what `docker/entrypoint.sh`, Compose `prepare-data`, and `scripts/deploy.sh` do when the file is missing). It converted them again and reached `Done`. `config/` did not change, because the values are the same.
4. Paper 26.3 build 273 booted the upgraded copy. It logged `Loading a newer configuration than is supported (32 > 31)` (and `33 > 31` for world configs), then **still opened the 26.4 world, reached `Done`, and saved its chunks.** Paper does not refuse the downgrade, so it does not protect the world. Restore from backup instead.
5. On 2026-12-12, `tests/paper-plugin-boot.sh` booted Paper 26.4 build 62 in an empty directory with the three jars as they ship: built against `26.3.build.273-stable`, with `api-version: "26.3"`. All three enabled. `Done` in about 6 s, clean `stop`. The same script passed on 26.3 build 273.

### What the first 26.4 boot rewrote

- `bukkit.yml` and `spigot.yml` are **gone**. Paper logs `Converted bukkit.yml into paper-global.yml`, moves both files to `config/legacy-backup/bukkit.yml.old` and `spigot.yml.old`, and leaves `bukkit.yml-README.txt` and `spigot.yml-README.txt` in the server root. `aliases` in `bukkit.yml` is dropped (`Dropped options from bukkit.yml that are no longer used: aliases`).
- `config/paper-global.yml`: `_version` 31 → 32. The `bukkit.yml` and `spigot.yml` settings now live here: new `advancements`, `attributes.overrides`, `logging`, `messages.kick.*`, `players` (`player-auto-save` moved to `players.auto-save`), `stats`, `world-generators`, and settings such as `connection-throttle`, `netty-threads`, `permissions-file`, `update-folder`, `restart-script`, and `timeout-seconds`. `proxies.bungee-cord.enabled` replaces `spigot.yml` `settings.bungeecord`.
- `config/paper-world-defaults.yml`: `_version` 31 → 33. Spigot world settings moved here: `spawn-limits`, `ticks-per` spawns, `mob-spawn-range`, `item-despawn-rate`, activation and tracking ranges, `view-distance`, and the structure seeds. The seeded values carried over (for example `spawn-limits.monster: 70`, `mob-spawn-range: 8`, `item-despawn-rate: 6000`).
- Each world's `dimensions/minecraft/*/paper-world.yml`: `_version` 31 → 33.
- `server.properties`: new keys `allowed-connection-ids=`, `enable-legacy-status=true`, `key-rotation-period-seconds=60`, `status-contact-details=`. Existing values unchanged.
- `.paper/version_history.json` records `26.3-273` → `26.4-62`.
- Proxy settings after the merge: `proxies.velocity.enabled: false`, `proxies.proxy-protocol: false`, `proxies.bungee-cord.enabled: false`. `online-mode=true` unchanged.

The repo still tracks the 26.3-shaped `bukkit.yml`, `spigot.yml`, and `_version: 31` Paper configs, and every seeding path copies them back when the live file is missing. Step 3 above shows 26.4 converts them again without harm while their values match the merged files. A live edit to a converted setting in `config/` would be overwritten the next time the legacy file is reseeded. Moving the tracked configs to the 26.4 layout is a follow-up once 26.4 is live.

## Before switching to 26.4

Do these in order. Until they are done, the pins stay on 26.3.

1. **Paper publishes a `STABLE` 26.4 build.** Pin that build and its SHA-256, not build 62.
2. **Geyser and Floodgate have released 26.4 builds**, and both enable on that Paper build. Until then, Bedrock players cannot join.
3. **WorldEdit, Multiverse-Core, Parkour, and DeathBan Pro** are confirmed on 26.4, on a copy of `/data`.
4. **Every Java player is on a 26.4 client**, or ViaBackwards is added on purpose.
5. **Full backup** of the live `/data`: every world, `config/`, `bukkit.yml`, `spigot.yml`, and `server.properties`. Verify that it restores. Rollback is restore-only.
6. **Boot 26.4 on a copy of the live `/data`** and run step 8 of the manual checklist below: login with compression 256 and -1, reconnect, a second account. Confirm the proxies are still off after the config merge.
7. **Decide what to do with the tracked `bukkit.yml`, `spigot.yml`, and `_version: 31` configs.** Today every seeding path puts the legacy files back, and 26.4 converts them again.
8. **Move every pin in one change:** `server/.paper-version`, `docker/Dockerfile` (`MC_VERSION`, `PAPER_BUILD`), both `build-args` blocks in `.github/workflows/docker.yml`, `docker/docker-compose.yml` (`VERSION`, `PAPER_BUILD`), `paper-api` in `gradle/libs.versions.toml`, `minecraftVersion` in `gradle.properties`, the fallback version in `scripts/update-paper.sh`, the release notes in `.github/release-drafter.yml` and `.github/workflows/release.yml`, and the versions named in `README.md`, `CLAUDE.md`, `CONTRIBUTING.md`, and `docker/README.md`. Commit `9a68dd1` in pull request #152 is that change for build 62.
9. **Retire the alpha check.** Delete `.github/workflows/paper-compat.yml`, or point it at the next Paper line.

## Do not install 26.3 builds 271 or 272

Build 271 (`f03aa8b`) changed `PlayerKickEvent` `leaveMessage` null handling. That regressed the default disconnect leave message. Build 272 has the same regression. Build 273 (`f9a9898`) fixes it. The pinned build is 278, which includes that fix.

`server/.paper-version`, Gradle `paper-api` `26.3.build.278-stable`, and `docker/Dockerfile` (`MC_VERSION` / `PAPER_BUILD`) are on 26.3 build 278. `scripts/update-paper.sh` still denies build ids 271 and 272 when it resolves Minecraft 26.3, so a request for the latest 26.3 stable build skips them. The deny list is 26.3-only: the same build numbers on another Minecraft version are unrelated.

## Upstream changes

### Build 228 — fire damage is a block-damage event

Commit `2e549d6` ("Call EntityDamageByBlockEvent for fire damage", #12235), 2026-10-29. This is the only commit in build 228.

Standing in fire now goes through `DamageSource.eventBlockDamager`, so the Bukkit event is `EntityDamageByBlockEvent` (cause `FIRE`, damager is the fire block). That event still extends `EntityDamageEvent`. The same commit removes the early `DamageTypes.IN_FIRE` → `DamageCause.FIRE` mapping that used to run before the block-damager branch. Burning damage (`FIRE_TICK`) is unchanged and is not a block event.

`DamageCause.DRAGON_BREATH` was **not** deprecated by this commit. On current Paper `main` it is already `@Deprecated(since = "1.21.5")`, with javadoc that vanilla reports dragon breath as `ENTITY_ATTACK` unless a command or plugin forces the old cause. `CraftEventFactory` still assigns `DRAGON_BREATH` when the damage type is dragon breath and an entity damager is present. No commit in the builds checked on 2026-11-02 (228–237) mentions dragon breath, and build 258's own commit does not either.

### Build 229 — a cancelled splash no longer puts fires out

Commit `ff31a2c` ("Fix cancelled PotionSplashEvent putting out fires", #12194), 2026-10-29. Cancelling `PotionSplashEvent` now stops a water splash or lingering potion from extinguishing fire. This matches the long-standing report in PaperMC/Paper#11981.

### Build 233 — respawn search covers the whole square

Commit `f728a12` ("Fix respawn radius only covering part of the square", #14390), 2026-10-31. `PlayerSpawnFinder` used the attempt cap as the modular area, so some radii (the comment calls out 51×51, where 17 is not coprime) never sampled the full `(2r+1)²` square around the world spawn. The area and the attempt cap are now separate (`MC-302446`). This is the vanilla no-bed / no-respawn-anchor search. A plugin that sets the respawn location on `PlayerRespawnEvent` does not go through this search.

## First-party plugins

`example-plugin`, `blackjack-plugin`, and `fart-plugin` were read in full. `paintball-autojoin-plugin` was added after that read. It schedules `/pb join` and `/pb start` from `PlayerJoinEvent`, and after a match it polls RPE Paintball's arena phase so a Ready lobby can start the next round. It does not listen for damage, potions, or respawn. `arena-announcer-plugin` registers RPE Paintball's custom events (`ai.resourcepack.addons.paintball.api.event.*`) by reflection when that plugin is present. Vanilla PvP damage and death listeners are registered only when `adapters.vanilla-pvp.mode` is `allowlist` and `worlds` is non-empty. The shipped config leaves that off, so a boot does not register them. The boot check includes ArenaAnnouncer. It also builds RPEngine and RPE Paintball from `docker/bundled-plugins.lock`, and requires ArenaAnnouncer to hook the paintball events and PaintballAutoJoin to log that both plugins are installed. `BUNDLED_PLUGINS=0` boots without those jars; the paintball adapter then stays dormant.

| Concern | Result |
| --- | --- |
| `EntityDamageEvent` / `EntityDamageByBlockEvent` listeners | None in the shipped config. ArenaAnnouncer registers `EntityDamageByEntityEvent` only after an operator allowlists Vanilla PvP worlds, and only for a player attacker. It does not listen for `EntityDamageByBlockEvent`, so fire contact cannot be handled twice. |
| Admin or permission immunity | None. Creative, spectator, and invulnerability stay vanilla. |
| Life or death counters | None on the boot path. Vanilla PvP keeps an in-memory streak only in allowlisted worlds, which the shipped config does not enable. A fatal fire hit is not a player-versus-player event, so it cannot increment that streak. |
| `DamageCause.DRAGON_BREATH` | No references. |
| `PotionSplashEvent` | No listeners, so nothing cancels a splash. No region or arena plugin is in this repo. Parkour course invincibility is the Parkour plugin and the `fire_damage` gamerule, not a splash-cancel. |
| Respawn | No `PlayerRespawnEvent` listener and no plugin-chosen spawn. Bed and respawn-anchor handling stay vanilla. The build 233 fix applies to the world-spawn square. |

DeathBan Pro is named in `CLAUDE.md` and has no source here, so it was not audited. If that jar is still deployed, retest it: a fatal fire hit now arrives as `EntityDamageByBlockEvent`.

## Config migrated by booting 26.3.237

The running pin is build 278. A first boot of build 237 rewrote three files in place. `_version` stayed 31. The values below are what that boot wrote; behavior that was already set is unchanged.

- `server/config/paper-global.yml`: `commands.time-command-affects-all-worlds` moved to `time.affects-all-worlds` (still false). Dropped `logging.deobfuscate-stacktraces`, `misc.fix-far-end-terrain-generation`, `misc.send-full-pos-for-item-entities`, and `unsupported-settings.compression-format`. Added `misc.catchup-ticks`, `misc.max-tracking-combat-entries`, `unsupported-settings.oversized-item-component-sanitizer`, and `update-checker.enabled`.
- `server/config/paper-world-defaults.yml`: new chunk-unload, tree-snow, and command-block time-format keys, plus `unsupported-settings.ticking`.
- `server/spigot.yml`: `config-version` 12 → 13, and a `seed-abandonedcamp` salt.

Paper still tries to save these files on later startups. The live copies have to be writable. Current Compose bind-mounts the repo files read-only at `/mnt/config` and `prepare-data` copies them onto the volume. A read-only bind of the live path logs a save error and still reaches `Done`. The custom image copies `/opt/minecraft/defaults` into `/data` only when the target is missing. A 26.4 first boot merges those writable copies; see below.

## Paper 26.4 config merge

Boot 26.4 against a **copy** of `/data` first. The first start merges and rewrites the seeded configs (observed results are in the boot test above):

- `bukkit.yml`
- `spigot.yml`
- `config/*` (`paper-global.yml`, `paper-world-defaults.yml`)

The custom image keeps the repo copies under `/opt/minecraft/defaults`. `docker/entrypoint.sh` copies each file into `/data` only if that path is missing, and later boots leave the existing file for Paper to migrate. Compose does the same: the repo files are read-only at `/mnt/config`, and the live `bukkit.yml`, `spigot.yml`, and `config/*` on the `minecraft-data` volume are the writable copies. A read-only mount of those live paths makes the merge fail its save. Paper logs the error and can leave a half-written file. The 26.3 note above is that same save error; 26.4's first boot rewrites more of each file.

After that boot of the copy, the proxy settings have to still be off:

- `config/paper-global.yml`: `proxies.velocity.enabled` is `false`, and `proxies.proxy-protocol` is `false`
- `config/paper-global.yml`: `proxies.bungee-cord.enabled` is `false` (26.4 moves `spigot.yml` `settings.bungeecord` here)

`proxies.velocity.online-mode` and `proxies.bungee-cord.online-mode` are `true` in the seeded file. Those are the mode used if a proxy is enabled. `server.properties` `online-mode` stays `true`.

## Why there is no MockBukkit test for these cases

The existing tests are plain JUnit (blackjack rules). MockBukkit `org.mockbukkit.mockbukkit:mockbukkit-v26.3:4.119.0` (2026-10-29) is built against `paper-api` **26.3.build.200-stable**, which is older than builds 228, 229, and 233. It cannot reproduce the server patches, and there is no plugin listener for it to call. Those three fixes are in `paper-server`, not in code this repo can unit-test. The manual checklist below is the coverage for them.

## 26.4 login change

[Minecraft 26.4 Snapshot 5](https://www.minecraft.net/en-us/article/minecraft-26-4-snapshot-5) (2026-10-20) is a preview. Wiki protocol id for that snapshot is `1073742167` (`0x40000157`); later snapshots can change it. Data pack `125.0`, resource pack `100.2`, Java 25.

Encryption and compression are no longer applied the moment both sides see the old packet. The server sends connection options on one of:

| Server → client | Client → server |
| --- | --- |
| `minecraft:login_finished` | `minecraft:login_acknowledged` |
| `minecraft:apply_options` | `minecraft:options_applied` |

Packets after the acknowledgement use the new settings. The old immediate switch could desynchronize compression (fixed as `MC-308621`).

### What this repo actually uses

| Piece | In this repo | 26.3 target | 26.4 status (checked 2026-12-11; Paper rechecked 2026-12-24; Floodgate rechecked 2026-12-24; Geyser rechecked 2026-12-24) |
| --- | --- | --- | --- |
| Paper | Docker, `server/.paper-version`, Gradle `paper-api` `26.3.build.278-stable` | 26.3 build 278 | Not pinned. 26.4 builds exist, all on channel `ALPHA`; the newest on 2026-12-24 is still build 71 (2026-12-16T12:39:46Z). Fill also lists 26.4.1; the newest on 2026-12-24 is build 88 (2026-12-23T17:45:45Z, channel `BETA`). CI boots 26.4 build 62 with the first-party jars as a compatibility signal. |
| First-party plugins | Bukkit/Paper API and LiteCommands 3.11.0 (commands only) | Compile against 26.3 build 278 | The jars built against 26.3 build 273 load and enable on 26.4 build 62. The source also compiles without warnings against `26.4.build.62-alpha` (`-PpaperApi`), and all plugin tests pass. No NMS (`net.minecraft`), ProtocolLib, PacketEvents, ViaVersion, or Netty pipeline code. |
| Velocity | `server/config/paper-global.yml` has `proxies.velocity.enabled: false`. The Compose service is commented out. | Not deployed. Released line is **4.3.1** (2026-10-27), a packet-validation fix, not a protocol bump. | [Velocity#1913](https://github.com/PaperMC/Velocity/pull/1913), the 26.4 work, merged 2026-12-07. It is only in `4.3.2-SNAPSHOT`; the newest release is still 4.3.1, which does not speak `apply_options` / `options_applied`. Do not enable the proxy on a 26.4 server until a release has it. |
| BungeeCord | `server/spigot.yml` `settings.bungeecord: false` | Not deployed | Same login change. No BungeeCord jar is pinned here. |
| Geyser-Spigot | Not vendored (`server/plugins/` is empty in git). `CLAUDE.md` expects it. `docker/Dockerfile` does not pin a Geyser build. | **2.12.1 build 1280** (Geyser download API, 2026-10-31) for Java 26.3 | **No 26.4 build.** 2.12.2 build 1333 fails to enable on Paper 26.4 build 62 (`ClassNotFoundException: net.minecraft.commands.synchronization.ArgumentTypeInfos`, seen in the mc-dad-server image boot test). Newest on the Geyser download API is 2.12.2 build 1352 (2026-12-23T20:10:24Z, commit `9cab184`, Spigot SHA-256 `8f680aa87cd4fb4e8f8369584e32709610b0351cda5d094d71ec9f05a0c77829`), still Java 26.3: build 1334 updates ViaProxy API usage (#6996), build 1335 fixes gamerule category ids (#6972), build 1336 fixes recovery compasses when custom dimensions are involved (#6970), build 1337 bumps libdatachannel (#7003), build 1338 attaches leashes whose holder spawns after the leashed mob (#7000), build 1339 fixes rotated multiline text displays (#6999), build 1340 indicates Bedrock Edition 26.71 support (#7013), build 1341 resets effects (#7015), build 1342 skips custom block mappings with a duplicate name instead of failing startup (#7016), build 1343 removes a leaky tag descriptor cache (#7019), build 1344 fixes smithing and stonecutter recipes occasionally missing and duplicate netId for server-side recipes (#7008), build 1345 fixes uiProfile and inputMode being swapped in BedrockData#of (#7041), build 1346 ignores the entity pitch when placing billboarded text displays (#7030), build 1347 aims item uses on blocks at the clicked point (#7046), build 1348 fixes recipe re-sending (#6949), build 1349 only overrides a custom elytra with the vanilla one for the session player (#7047), build 1350 always sends the text color of text displays (#7031), keeps horizontal text displays turned by the entity's yaw (#7032), turns the translation of text displays with the entity (#7033), and hides or shows text displays with zero or flipped scales like Java (#7034), build 1351 ends bold and italic where Java does in text displays (#7045), and build 1352 supports the new skin conversion endpoints of the new Global API (#7037). Work is on the `feature/26.4` branch (updated 2026-12-24), open as [Geyser#7018](https://github.com/GeyserMC/Geyser/pull/7018), which now targets Java 26.4.1. Community PR [Geyser#6982](https://github.com/GeyserMC/Geyser/pull/6982) closed unmerged on 2026-12-17. Bedrock players cannot join a 26.4 server until a 26.4 build ships. |
| Floodgate | Not vendored | **2.2.5 build 141** (2026-09-17), the build that moved to 26.3. Newest on 2026-12-24 is **2.2.5 build 143** (2026-12-16T15:09:22Z). | Build 141 fails to enable on Paper 26.4 build 62 (`NullPointerException: startClientVerification cannot be null`). Build 142 changes CI only. Build 143's changelog is "Update to 26.4" ([Floodgate#694](https://github.com/GeyserMC/Floodgate/pull/694), merged 2026-12-16). Build 143 has not been boot-tested here. Retest with Geyser once Geyser ships a 26.4 build. |
| WorldEdit | Not vendored. `CLAUDE.md` says 7.4.6. | **7.4.6** (Hangar, Paper 1.21.4–26.3, 2026-10-15) | Hangar's newest, 7.4.6, lists Paper up to 26.3, not 26.4. Block API only; retest `//set`, `//copy`, `//stack` on a copy before relying on it. |
| Multiverse-Core | Not vendored. `CLAUDE.md` says 5.9.0. | **5.9.0** (Hangar, 1.18.2–26.4, 2026-12-18) | 5.9.0 lists Paper up to 26.4 and has not been boot-tested here. On 26.4, 5.8.2 enables but warns that `bukkit.yml` is missing, so default world generators from it are not loaded. Retest world loading (`mv list`, `mv tp`) on a copy. 5.5.2 does not list 26.3. |
| Parkour (A5H73Y) | Not vendored. Docs say 7.2.5. | Newest release is **7.2.8** (2026-06-24). CurseForge lists it through **26.2**, not 26.3. | Not listed for 26.3 or 26.4. Course deaths are this plugin's counter. Retest courses and checkpoints on a copy. It does not implement the login protocol. |
| RPEngine | Built from `KevinTCoughlin/rp-engine` commit `4b3c1ca` in `docker/bundled-plugins.lock` (fork of resourcepack-ai/rp-engine) | **0.3.8**, the version string in that commit. It is main, one commit after `2d07dfc`, which keeps DialogDatapack from deleting the dialog files it just wrote. Paintball's `MIN_ENGINE` is 0.2.3, so 0.3.8 is new enough. `api-version` is `1.19`. The 26.3 boot in CI is the enable check. | **Not booted on 26.4 build 62.** `behindProxy` still calls `getServer().spigot().getConfig()` and catches only `RuntimeException`. On 0.3.6 that call threw `NoSuchMethodError: org.bukkit.Server$Spigot.getConfig()` and the plugin disabled itself. This commit does not change that call, so the 26.4 signal still uses `BUNDLED_PLUGINS=0`. |
| RPE Paintball | Built from `KevinTCoughlin/rpe-paintball` commit `5eb1d0d` (no GitHub release on the fork) | Version string **0.5.2**, plus the Paper 26.3 marker-firing fix and the game event API. Depends on RPEngine. Enables on 26.3 build 278, and ArenaAnnouncer hooks its events there. | **Does not enable on 26.4 build 62**, because RPEngine did not. `NoClassDefFoundError: ai.resourcepack.engine.RPEnginePlugin`. ArenaAnnouncer's hook then throws `zip file closed` on that classloader, so the 26.4 signal boots with `BUNDLED_PLUGINS=0`. |
| DeathBan Pro | Named in `CLAUDE.md` only | Unknown; no jar in git | Retest fatal fire and respawn if it is still installed. |
| ViaVersion / ViaBackwards / ProtocolLib / PacketEvents | Not referenced in Gradle or `server/plugins` | Do not add them for 26.3 | ViaVersion **5.13.0** (2026-12-11) adds 26.4 client support, so 26.4 clients can join a 26.3 server: an alternative to upgrading the world now. ViaBackwards **5.13.0** adds 26.4 server support, so 26.3 clients could join a 26.4 server. Neither is installed here. |

`network-compression-threshold=256` in `server.properties` means login compression is on. That is the setting the 26.4 acknowledgement change is meant to make safe. Leave it at 256 for 26.4 and test both values (checklist step 8).

## Stop before the server is ready

Minecraft 26.4 Pre-Release 1 rejects console commands while the server is starting. `docker/entrypoint.sh` turns SIGTERM into the console command `stop`: tini forwards the signal to the entrypoint, and Java is a child, so Docker does not kill the JVM immediately. On 26.3 that write is accepted during startup. On 26.4 the server drops it until it logs `Done (`. A dropped `stop` leaves Java running until Docker's stop timeout sends SIGKILL.

The entrypoint watches `/data/logs/latest.log` for `Done (` (the same line Paper writes to stdout). SIGTERM before that line is stored, and `stop` is written once the line appears. SIGTERM after that line still writes `stop` immediately, which is the path used when a 26.3 server is already up. If the JVM is still alive afterward and the log has no shutdown line (`Stopping the server`, `Stopping server`, `Saving players`, `Saving worlds`, or `All dimensions are saved`), `stop` is written once more. The wait is two real seconds, not whole-second clock ticks. After a shutdown line is present, it is not written again, so a server that is already stopping does not receive a second `stop`.

`tests/docker-stop-early.sh` runs in the Docker workflow. It starts the image and runs `docker stop` within a few seconds, before `Done (`, and passes when the container exits 0 inside the stop grace period. `tests/entrypoint-stop.sh` runs the same entrypoint with a fake JVM. Neither test is pointed at the live server.

## Manual checklist

Live server only. Run against Paper 26.3 build 278 with the first-party jars, then again with Geyser 2.12.1-b1280, Floodgate 2.2.5-b141, WorldEdit 7.4.6, and Multiverse-Core 5.9.0 if those are deployed.

1. **Boot.** `./setup.sh` then `./scripts/start.sh` on Java 25. Log contains `Done` and `26.3-278`. No crash report. `Done` alone is not a pass: an older jar and a server still passing `-XX:+ZGenerational` both reach `Done`.
   - **Stale jar.** Leave `.paper-version` at `26.3-278`, replace `paper.jar` with any other file, and run `./scripts/update-paper.sh`. It must refuse to stay on that file and re-download build 278 (the newest 26.3 stable build; 271 and 272 stay denied). A script that prints "Already at latest version" here is still broken.
   - **ZGC.** Stop the server, then `GC_TYPE=zgc ./scripts/start.sh`. The process command line includes `-XX:+UseZGC` and does not include `ZGenerational`. The log does not contain `Ignoring option ZGenerational`.
   - **Docker.** `docker compose up` from `docker/` with `VERSION=26.3` and `PAPER_BUILD=278`, and the health check goes green.
2. **Direct fire, once.** Survival player, no resistance or fire protection, standing in fire until death. One death message. If a death-ban or parkour death counter is installed, it increments by one. An operator in creative, and a player with vanilla invulnerability, takes no damage.
3. **Burn tick.** Light a player, then leave the fire block. Further damage is `FIRE_TICK` only. Still one death when health reaches zero.
4. **Dragon breath.** Stand in dragon's breath. Confirm the server does not require a plugin to translate `DRAGON_BREATH`; no first-party plugin branches on that cause.
5. **Cancelled splash.** On a throwaway world, place fire, cancel `PotionSplashEvent` from a temporary test plugin (none of the shipped plugins do this), and throw a water splash potion. The fire stays. Without the cancel, the same potion puts the fire out.
6. **Respawn square.** World spawn set. The gamerule is `minecraft:respawn_radius` (`/gamerule minecraft:respawn_radius 25`). `spawnRadius` is the old name and is not the key Paper 26.3 reads. Radius 25 is the 51×51 square called out in the fix: 17 divides 51×51, and that area is larger than the old 1024-attempt cap. The default radius 10 is only 21×21, which the unpatched search already covered, so a test at 10 can pass on a server that still has the bug. No bed and no respawn anchor. Die repeatedly and record X/Z. Positions should be able to land on the full square, including corners, not only a band. Then set a bed, die, and confirm respawn is the bed. Break the bed, die, and confirm the search is used again.
7. **Plugin respawn.** Nothing in this repo sets a respawn location. If DeathBan or Parkour is installed, die on a course and confirm it still sends the player to that plugin's spawn exactly once.
8. **26.4 login.** On a copy of `/data` with the 26.4 build that will be pinned, before the live upgrade. The Bedrock and proxy cases wait for the Geyser, Floodgate, and Velocity releases above.
   - Java client on that same version: fresh login, disconnect, reconnect, then a second account while the first stays online. Chat and move after each.
   - Repeat with `network-compression-threshold=256` (the value in `server.properties`) and once with compression disabled (`-1`). Failure looks like an instant disconnect or a malformed-packet / bad packet id error after login success.
   - Online-mode (encryption) and, if you use it, offline-mode.
   - If Velocity is turned on: the same Java cases through the proxy, using a Velocity release that contains the 26.4 work (not 4.3.1).
   - Bedrock through Geyser on UDP 19132: join, disconnect, reconnect, with Floodgate on. Then, only if you run Geyser on the proxy, the same through Geyser-Velocity.
   - **Config merge.** On a copy of `/data`, after the first 26.4 boot, `proxies.velocity.enabled`, `proxies.proxy-protocol`, and `proxies.bungee-cord.enabled` in `config/paper-global.yml` are still false.

## Image check (not the live server)

`tests/docker-stop-early.sh` starts the custom image and runs `docker stop` within a few seconds of startup, before `Done (`. The container must still log `Done (`, then a world save, and exit 0 inside the stop grace period. Exit 137 means the early `stop` was dropped and Docker killed the JVM.
