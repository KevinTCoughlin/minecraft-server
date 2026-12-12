# Paper 26.4 build 62 (ALPHA), and the 26.3 build 273 history

The previous pin was **Paper 26.3 build 273** (published 2026-12-01T09:41:35Z, channel `STABLE`, SHA-256 `2279e4e07120679c8847eee24565b37494b8189b7fd9f33767a3757f2f041364`) on **Java 25**. The server jar is `paper-26.3-273.jar` at `https://fill-data.papermc.io/v1/objects/2279e4e07120679c8847eee24565b37494b8189b7fd9f33767a3757f2f041364/paper-26.3-273.jar`. Build 273 is the newest stable 26.3 build on 2026-12-03. Its commit is `f9a9898` ("Fix default disconnect not showing leave message (#14530)"). It includes the three fixes below, which landed in builds 228, 229, and 233. Build 258 (2026-11-22) added PlayerAdvancementCriterionRevokeEvent and PlayerAdvancementRevokeEvent (#14445) and does not touch damage, potions, or respawn. Build 270 (2026-11-29, the previous pin) fixed "parts of legacy ping event results being ignored (#14528)". This was the pin before the 26.4 build 62 change above, and is what to restore with a pre-26.4 backup.

Checked against `https://fill.papermc.io/v3/projects/paper/versions/26.3/builds/273` on 2026-12-03. The downloaded jar matches the SHA-256 above.

## Paper 26.4 build 62 (ALPHA) pin

This branch pins **Paper 26.4 build 62** on **Java 25**: published 2026-12-11T16:29:44Z, channel `ALPHA`, commit `ea3937e` ("Add config docs export and generate Paper configs with --initSettings"), SHA-256 `3d8c1dca473016be9adbb909be6554d2d5261bd0e00464e8270dddf84dc6fcd1`, 55680521 bytes. The jar is `paper-26.4-62.jar` at `https://fill-data.papermc.io/v1/objects/3d8c1dca473016be9adbb909be6554d2d5261bd0e00464e8270dddf84dc6fcd1/paper-26.4-62.jar`. Checked against `https://fill.papermc.io/v3/projects/paper/versions/26.4/builds` on 2026-12-11; the downloaded jar matches. Gradle `paper-api` is `26.4.build.62-alpha` and plugin.yml `api-version` is `26.4`.

The jar's `version.json`: Minecraft 26.4, world version 5136, protocol 778, data pack 129.0, resource pack 104.0, Java 25.

Before this goes live:

- **Paper marks 26.4 ALPHA.** No 26.4 build is `STABLE` yet. Wait for one, or accept alpha builds on the live world.
- **The world upgrade is irreversible.** The first 26.4 boot upgrades every world and rewrites the configs (below). Take a full backup of `/data` (every world, `config/`, `bukkit.yml`, `spigot.yml`) first. Rolling back means restoring that backup, not swapping the jar.
- **Every Java player needs a 26.4 client.** A 26.3 client cannot join a 26.4 server unless ViaBackwards is installed.
- **Bedrock players are cut off until Geyser and Floodgate ship 26.4.** See the plugin table below.

`scripts/update-paper.sh` follows `.paper-version` to the newest build of that version. 26.4 has no `STABLE` build, so it takes the newest `ALPHA` build, which can be newer than 62.

## 26.4 build 62 boot test (scratch copy, not the live server)

Run on 2026-12-11 in throwaway `eclipse-temurin:25-jre` containers (memory 3 GB, a random loopback port, RCON off), with the repo's `server/` configs on a scratch directory. The live server, its volume, and RCON were not touched.

1. Paper 26.3 build 273 booted the tracked configs and generated a fresh `parkour-spiral` world, then stopped.
2. Paper 26.4 build 62 booted a copy of that directory with the `example`, `blackjack`, and `fart` jars built against `26.4.build.62-alpha`. All three loaded and enabled. `Done` in about 7 s, clean `stop`.
3. 26.4 booted again after `bukkit.yml` and `spigot.yml` were put back from the repo (what `docker/entrypoint.sh`, Compose `prepare-data`, and `scripts/deploy.sh` do when the file is missing). It converted them again and reached `Done`. `config/` did not change, because the values are the same.
4. Paper 26.3 build 273 booted the upgraded copy. It logged `Loading a newer configuration than is supported (32 > 31)` (and `33 > 31` for world configs), then **still opened the 26.4 world, reached `Done`, and saved its chunks.** Paper does not refuse the downgrade, so it does not protect the world. Restore from backup instead.

### What the first 26.4 boot rewrote

- `bukkit.yml` and `spigot.yml` are **gone**. Paper logs `Converted bukkit.yml into paper-global.yml`, moves both files to `config/legacy-backup/bukkit.yml.old` and `spigot.yml.old`, and leaves `bukkit.yml-README.txt` and `spigot.yml-README.txt` in the server root. `aliases` in `bukkit.yml` is dropped (`Dropped options from bukkit.yml that are no longer used: aliases`).
- `config/paper-global.yml`: `_version` 31 → 32. The `bukkit.yml` and `spigot.yml` settings now live here: new `advancements`, `attributes.overrides`, `logging`, `messages.kick.*`, `players` (`player-auto-save` moved to `players.auto-save`), `stats`, `world-generators`, and settings such as `connection-throttle`, `netty-threads`, `permissions-file`, `update-folder`, `restart-script`, and `timeout-seconds`. `proxies.bungee-cord.enabled` replaces `spigot.yml` `settings.bungeecord`.
- `config/paper-world-defaults.yml`: `_version` 31 → 33. Spigot world settings moved here: `spawn-limits`, `ticks-per` spawns, `mob-spawn-range`, `item-despawn-rate`, activation and tracking ranges, `view-distance`, and the structure seeds. The seeded values carried over (for example `spawn-limits.monster: 70`, `mob-spawn-range: 8`, `item-despawn-rate: 6000`).
- Each world's `dimensions/minecraft/*/paper-world.yml`: `_version` 31 → 33.
- `server.properties`: new keys `allowed-connection-ids=`, `enable-legacy-status=true`, `key-rotation-period-seconds=60`, `status-contact-details=`. Existing values unchanged.
- `.paper/version_history.json` records `26.3-273` → `26.4-62`.
- Proxy settings after the merge: `proxies.velocity.enabled: false`, `proxies.proxy-protocol: false`, `proxies.bungee-cord.enabled: false`. `online-mode=true` unchanged.

The repo still tracks the 26.3-shaped `bukkit.yml`, `spigot.yml`, and `_version: 31` Paper configs, and every seeding path copies them back when the live file is missing. Step 3 above shows 26.4 converts them again without harm while their values match the merged files. A live edit to a converted setting in `config/` would be overwritten the next time the legacy file is reseeded. Moving the tracked configs to the 26.4 layout is a follow-up once 26.4 is live.

## Do not install 26.3 builds 271 or 272

Build 271 (`f03aa8b`) changed `PlayerKickEvent` `leaveMessage` null handling. That regressed the default disconnect leave message. Build 272 has the same regression. Build 273 (`f9a9898`) fixes it, and that is the pinned build.

`server/.paper-version`, Gradle `paper-api` `26.3.build.273-stable`, and `docker/Dockerfile` (`MC_VERSION` / `PAPER_BUILD`) are on 26.3 build 273. `scripts/update-paper.sh` still denies build ids 271 and 272 when it resolves Minecraft 26.3, so a request for the latest 26.3 stable build skips them. The deny list is 26.3-only: the same build numbers on another Minecraft version are unrelated.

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

`example-plugin`, `blackjack-plugin`, and `fart-plugin` were read in full.

| Concern | Result |
| --- | --- |
| `EntityDamageEvent` / `EntityDamageByBlockEvent` listeners | None. Fire contact cannot be handled twice. |
| Admin or permission immunity | None. Creative, spectator, and invulnerability stay vanilla. |
| Life or death counters | None. Nothing can increment twice on one fatal fire hit. |
| `DamageCause.DRAGON_BREATH` | No references. |
| `PotionSplashEvent` | No listeners, so nothing cancels a splash. No region or arena plugin is in this repo. Parkour course invincibility is the Parkour plugin and the `fire_damage` gamerule, not a splash-cancel. |
| Respawn | No `PlayerRespawnEvent` listener and no plugin-chosen spawn. Bed and respawn-anchor handling stay vanilla. The build 233 fix applies to the world-spawn square. |

DeathBan Pro is named in `CLAUDE.md` and has no source here, so it was not audited. If that jar is still deployed, retest it: a fatal fire hit now arrives as `EntityDamageByBlockEvent`.

## Config migrated by booting 26.3.237

The running pin is build 273. A first boot of build 237 rewrote three files in place. `_version` stayed 31. The values below are what that boot wrote; behavior that was already set is unchanged.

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

| Piece | In this repo | 26.3 target | 26.4 status (checked 2026-12-11) |
| --- | --- | --- | --- |
| Paper | Docker, `server/.paper-version`, Gradle `paper-api` `26.4.build.62-alpha` | 26.3 build 273 | Pinned to **26.4 build 62**, channel `ALPHA`. No 26.4 build is `STABLE` yet. |
| First-party plugins | Bukkit/Paper API and LiteCommands 3.11.0 (commands only) | Compile against 26.3 build 273 | Compile without warnings against `26.4.build.62-alpha`; all plugin tests pass; all three load and enable on 26.4 build 62. No NMS (`net.minecraft`), ProtocolLib, PacketEvents, ViaVersion, or Netty pipeline code. |
| Velocity | `server/config/paper-global.yml` has `proxies.velocity.enabled: false`. The Compose service is commented out. | Not deployed. Released line is **4.3.1** (2026-10-27), a packet-validation fix, not a protocol bump. | [Velocity#1913](https://github.com/PaperMC/Velocity/pull/1913), the 26.4 work, merged 2026-12-07. It is only in `4.3.2-SNAPSHOT`; the newest release is still 4.3.1, which does not speak `apply_options` / `options_applied`. Do not enable the proxy on a 26.4 server until a release has it. |
| BungeeCord | `server/spigot.yml` `settings.bungeecord: false` | Not deployed | Same login change. No BungeeCord jar is pinned here. |
| Geyser-Spigot | Not vendored (`server/plugins/` is empty in git). `CLAUDE.md` expects it. | **2.12.1 build 1280** (Geyser download API, 2026-10-31) for Java 26.3 | **No 26.4 build, and 2.12.2 build 1333 fails to enable on Paper 26.4 build 62** (`ClassNotFoundException: net.minecraft.commands.synchronization.ArgumentTypeInfos`, seen in the mc-dad-server image boot test). Newest is 2.12.2 build 1333 (2026-12-10), still Java 26.3. Work is on the `feature/26.4` branch (last commit 2026-12-03) and a community PR, [Geyser#6982](https://github.com/GeyserMC/Geyser/pull/6982) (open). Bedrock players cannot join a 26.4 server until a 26.4 build ships. |
| Floodgate | Not vendored | **2.2.5 build 141** (2026-09-17), still the newest build, the one that moved to 26.3 | **No 26.4 build, and 2.2.5 build 141 fails to enable on Paper 26.4 build 62** (`NullPointerException: startClientVerification cannot be null`). 2.2.5 build 141 is still the newest. [Floodgate#694](https://github.com/GeyserMC/Floodgate/pull/694) "Update to 26.4" is open. Retest with Geyser once both ship. |
| WorldEdit | Not vendored. Docs say 7.4.0. | **7.4.6** (Hangar, Paper 1.21.4–26.3, 2026-10-15) | Hangar's newest, 7.4.6, lists Paper up to 26.3, not 26.4. Block API only; retest `//set`, `//copy`, `//stack` on a copy before relying on it. |
| Multiverse-Core | Not vendored. Docs say 5.5.2. | **5.8.2** (Hangar, 1.18.2–26.3, 2026-10-26) | Hangar's newest, 5.8.2, lists Paper up to 26.3, not 26.4. On 26.4 it enables but warns that `bukkit.yml` is missing, so default world generators from it are not loaded. Retest world loading (`mv list`, `mv tp`) on a copy. 5.5.2 does not list 26.3. |
| Parkour (A5H73Y) | Not vendored. Docs say 7.2.5. | Newest release is **7.2.8** (2026-06-24). CurseForge lists it through **26.2**, not 26.3. | Not listed for 26.3 or 26.4. Course deaths are this plugin's counter. Retest courses and checkpoints on a copy. It does not implement the login protocol. |
| DeathBan Pro | Named in `CLAUDE.md` only | Unknown; no jar in git | Retest fatal fire and respawn if it is still installed. |
| ViaVersion / ViaBackwards / ProtocolLib / PacketEvents | Not referenced in Gradle or `server/plugins` | Do not add them for 26.3 | ViaVersion **5.13.0** (2026-12-11) adds 26.4 client support, so 26.4 clients can join a 26.3 server: an alternative to upgrading the world now. ViaBackwards **5.13.0** adds 26.4 server support, so 26.3 clients could join a 26.4 server. Neither is installed here. |

`network-compression-threshold=256` in `server.properties` means login compression is on. That is the setting the 26.4 acknowledgement change is meant to make safe. Leave it at 256 for 26.4 and test both values (checklist step 8).

## Stop before the server is ready

Minecraft 26.4 Pre-Release 1 rejects console commands while the server is starting. `docker/entrypoint.sh` turns SIGTERM into the console command `stop`: tini forwards the signal to the entrypoint, and Java is a child, so Docker does not kill the JVM immediately. On 26.3 that write is accepted during startup. On 26.4 the server drops it until it logs `Done (`. A dropped `stop` leaves Java running until Docker's stop timeout sends SIGKILL.

The entrypoint watches `/data/logs/latest.log` for `Done (` (the same line Paper writes to stdout). SIGTERM before that line is stored, and `stop` is written once the line appears. SIGTERM after that line still writes `stop` immediately, which is the path used when a 26.3 server is already up. If the JVM is still alive afterward and the log has no shutdown line (`Stopping the server`, `Stopping server`, `Saving players`, `Saving worlds`, or `All dimensions are saved`), `stop` is written once more. The wait is two real seconds, not whole-second clock ticks. After a shutdown line is present, it is not written again, so a server that is already stopping does not receive a second `stop`.

`tests/docker-stop-early.sh` runs in the Docker workflow. It starts the image and runs `docker stop` within a few seconds, before `Done (`, and passes when the container exits 0 inside the stop grace period. `tests/entrypoint-stop.sh` runs the same entrypoint with a fake JVM. Neither test is pointed at the live server.

## Manual checklist

Live server only. Run against Paper 26.3 build 273 with the three first-party jars, then again with Geyser 2.12.1-b1280, Floodgate 2.2.5-b141, WorldEdit 7.4.6, and Multiverse-Core 5.8.2 if those are deployed.

1. **Boot.** `./setup.sh` then `./scripts/start.sh` on Java 25. Log contains `Done` and `26.3-273`. No crash report. `Done` alone is not a pass: an older jar and a server still passing `-XX:+ZGenerational` both reach `Done`.
   - **Stale jar.** Leave `.paper-version` at `26.3-273`, replace `paper.jar` with any other file, and run `./scripts/update-paper.sh`. It must refuse to stay on that file and re-download build 273 (the newest 26.3 stable build; 271 and 272 stay denied). A script that prints "Already at latest version" here is still broken.
   - **ZGC.** Stop the server, then `GC_TYPE=zgc ./scripts/start.sh`. The process command line includes `-XX:+UseZGC` and does not include `ZGenerational`. The log does not contain `Ignoring option ZGenerational`.
   - **Docker.** `docker compose up` from `docker/` with `VERSION=26.3` and `PAPER_BUILD=273`, and the health check goes green.
2. **Direct fire, once.** Survival player, no resistance or fire protection, standing in fire until death. One death message. If a death-ban or parkour death counter is installed, it increments by one. An operator in creative, and a player with vanilla invulnerability, takes no damage.
3. **Burn tick.** Light a player, then leave the fire block. Further damage is `FIRE_TICK` only. Still one death when health reaches zero.
4. **Dragon breath.** Stand in dragon's breath. Confirm the server does not require a plugin to translate `DRAGON_BREATH`; no first-party plugin branches on that cause.
5. **Cancelled splash.** On a throwaway world, place fire, cancel `PotionSplashEvent` from a temporary test plugin (none of the shipped plugins do this), and throw a water splash potion. The fire stays. Without the cancel, the same potion puts the fire out.
6. **Respawn square.** World spawn set. The gamerule is `minecraft:respawn_radius` (`/gamerule minecraft:respawn_radius 25`). `spawnRadius` is the old name and is not the key Paper 26.3 reads. Radius 25 is the 51×51 square called out in the fix: 17 divides 51×51, and that area is larger than the old 1024-attempt cap. The default radius 10 is only 21×21, which the unpatched search already covered, so a test at 10 can pass on a server that still has the bug. No bed and no respawn anchor. Die repeatedly and record X/Z. Positions should be able to land on the full square, including corners, not only a band. Then set a bed, die, and confirm respawn is the bed. Break the bed, die, and confirm the search is used again.
7. **Plugin respawn.** Nothing in this repo sets a respawn location. If DeathBan or Parkour is installed, die on a course and confirm it still sends the player to that plugin's spawn exactly once.
8. **26.4 login.** On a copy of `/data` with 26.4 build 62, before the live upgrade. The Bedrock and proxy cases wait for the Geyser, Floodgate, and Velocity releases above.
   - Java client on that same version: fresh login, disconnect, reconnect, then a second account while the first stays online. Chat and move after each.
   - Repeat with `network-compression-threshold=256` (the value in `server.properties`) and once with compression disabled (`-1`). Failure looks like an instant disconnect or a malformed-packet / bad packet id error after login success.
   - Online-mode (encryption) and, if you use it, offline-mode.
   - If Velocity is turned on: the same Java cases through the proxy, using a Velocity release that contains the 26.4 work (not 4.3.1).
   - Bedrock through Geyser on UDP 19132: join, disconnect, reconnect, with Floodgate on. Then, only if you run Geyser on the proxy, the same through Geyser-Velocity.
   - **Config merge.** On a copy of `/data`, after the first 26.4 boot, `proxies.velocity.enabled` and `proxies.proxy-protocol` are still false and `settings.bungeecord` is still false.

## Image check (not the live server)

`tests/docker-stop-early.sh` starts the custom image and runs `docker stop` within a few seconds of startup, before `Done (`. The container must still log `Done (`, then a world save, and exit 0 inside the stop grace period. Exit 137 means the early `stop` was dropped and Docker killed the JVM.
