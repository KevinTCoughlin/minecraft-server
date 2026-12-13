# ArenaAnnouncer

Arena callouts for any minigame on Paper 26.3. A hit dings the shooter and draws a hitmarker, a splat can shout "FIRST BLOOD!" or "MONSTER KILL!", a streak climbs from "KILLING SPREE!" to "GODLIKE!", and flags and the match start and end get their own lines.

This plugin does not use RPEngine. Vanilla Minecraft sounds work for Java and Bedrock with no resource pack. Named packs (`source`, `ut`, `quake`, or any pack in config) are extra clips in one shared Java zip and one shared Bedrock mcpack. `/announcer pack` switches which clip plays. The client keeps the same archive.

## Commands

| Command | Description | Permission |
| --- | --- | --- |
| `/announcer mute` | Toggle callouts for yourself | `arenaannouncer.use` (default: true) |
| `/announcer pack <name>` | Switch sound pack without reconnecting | `arenaannouncer.use` (default: true) |
| `/aa ...` | Alias of `/announcer` | same |
| `/announcer test <cue>` | Play one cue to yourself, even if you are muted | `arenaannouncer.admin` (default: op) |
| `/announcer reload` | Reload `config.yml` | `arenaannouncer.admin` (default: op) |
| `/announce <cue> [target] [key=value...]` | Play a cue from a command block, datapack, or another plugin | `arenaannouncer.trigger` (default: op) |

`target` is a player name, `@a`, `@s`, or `world:<world>`. From the console, name a target. Tokens fill `{killer}`, `{victim}`, `{actor}`, `{team}`, `{champion}`, `{flag}`, `{weapon}`, and `{mode}`.

Cue ids: `hit`, `hit_lethal`, `first_blood`, `double_kill`, `triple_kill`, `multi_kill`, `ultra_kill`, `monster_kill`, `killing_spree`, `rampage`, `dominating`, `unstoppable`, `godlike`, `shutdown`, `match_start`, `match_victory`, `match_champion`, `match_draw`, `flag_taken`, `flag_dropped`, `flag_returned`, `flag_capture` (`flag_captured` is the same cue).

## Callouts

| Moment | What plays |
| --- | --- |
| Hit, human shooter | Sound and a `✕` action-bar hitmarker, immediately. Higher pitch when the hit is lethal. |
| First kill of the match | FIRST BLOOD! |
| 2 / 3 / 4 / 5 / 6+ quick kills | DOUBLE KILL! / TRIPLE KILL! / MULTI KILL! / ULTRA KILL! / MONSTER KILL! |
| Streak 3 / 5 / 7 / 10 / 15 | KILLING SPREE! / RAMPAGE! / DOMINATING! / UNSTOPPABLE! / GODLIKE! |
| Victim was on a streak | SHUTDOWN! |
| Match start | GO! GO! GO! / FIGHT! |
| Team win / free-for-all winner / draw | team WINS! / champion WINS! / DRAW! |
| Flag pickup / drop / return / capture | FLAG TAKEN! / FLAG DROPPED! / FLAG RETURNED! / FLAG CAPTURED! |

Voice cues wait in a per-player queue. A line that is already playing is not replaced. The next line is the highest priority still waiting: match end, match start, first blood, flag capture, then the multi-kill rung, shutdown, the streak rung, then the other flag lines. Equal priority keeps arrival order. Hit beeps and hitmarkers skip the queue, so they do not cut off a voice line.

A single kill with no rung is quiet, because the hit beep already played. An abandoned match is quiet. Bot-versus-bot splats stay off unless `announce-bot-kills` is true. A human killer or a human victim is still announced. The hit beep is never played for a bot shooter. A flag that returns itself, with no actor, is still announced.

## Adapters

| Adapter | When it runs |
| --- | --- |
| RPE Paintball | Soft dependency. Listens for `PaintballHitEvent`, `PaintballKillEvent`, `PaintballMatchStartEvent`, `PaintballMatchEndEvent`, and `PaintballFlagEvent` by reflection when that plugin is installed. The server still boots when it is absent. Set `adapters.paintball.enabled: false` to ignore it. |
| Vanilla PvP | Off unless `adapters.vanilla-pvp.mode` is `allowlist` and `worlds` names at least one world. Then player-versus-player damage and deaths in those worlds are announced. Other worlds, including survival, stay quiet. Streaks and the multi-kill window are tracked here. First blood is the first kill in that world until `/announcer reload`. |
| Garrote | Soft dependency. If a Garrote build publishes `com.example.garrote.api.event.GarroteHitEvent`, `GarroteKillEvent`, `GarroteMatchStartEvent`, or `GarroteMatchEndEvent`, those are announced with the same getters as the paintball events. Otherwise Garrote stays installed and quiet. |
| Anything else | `AnnouncerAPI.trigger("first_blood", AnnouncerContext.player("Alex", mapOf("killer" to "Alex")))`, or register an `AnnouncerAdapter` with Bukkit's `ServicesManager` during your `onEnable`. `/announce` is the same hook for command blocks and datapacks. |

`AnnouncerAPI` is also registered as a Bukkit service. The static `trigger` call uses that service.

## Resource packs

See [packs/README.md](packs/README.md) for the folder layout and the Gradle task.

Java packs are sent from `AsyncPlayerConnectionConfigureEvent` (and from join if configuration did not send one) with Adventure `sendResourcePacks` and `replace(false)`, so the audio pack stacks beside any other server pack. Set `resource-pack.url` and `resource-pack.sha1` for a CDN. The embedded HTTP server is off by default and is not started when a url is set.

Bedrock packs are registered through Geyser's `GeyserDefineResourcePacksEvent` when Geyser-Spigot is present. The registration is skipped on a Java-only server.

## Configuration

`plugins/ArenaAnnouncer/config.yml` and `players.yml` (pack and mute, kept across reconnects).

| Key | Default | Meaning |
| --- | --- | --- |
| `enabled` | `true` | Turn callouts off without removing the jar |
| `default-pack` | `vanilla` | Pack for players who have not chosen one |
| `announce-bot-kills` | `false` | Also announce bot-versus-bot splats and bot flag actions |
| `multi-kill-window-ms` | `4000` | Vanilla PvP chain window. Paintball sends its own facts |
| `titles.*-ticks` | `5 / 30 / 8` | Title fade, stay, and fade out. The queue holds a voice line for that long |
| `adapters.vanilla-pvp.mode` | `disabled` | `allowlist` announces only the worlds listed in `worlds` |
| `resource-pack.enabled` | `false` | Send the Java zip. Vanilla sounds need this off |
| `resource-pack.embedded.enabled` | `false` | Serve the zip from the plugin when no external url is set |

Each cue under `cues:` has `enabled`, `title`, `subtitle`, `actionbar`, `sound` (a Bukkit sound name), `volume` (0 to 4), `pitch` (0.5 to 2), `color`, `queued`, and `priority`. `hit` also has `lethal-pitch`. Set `pack: vanilla` or `pack: <name>` on one cue to override the player's pack. A missing custom clip falls back to the vanilla sound.

Custom ids look like `announcer:source.first_blood`, `announcer:ut.double_kill`, and `announcer:quake.hit`.

## Building

```bash
./gradlew :plugins:arena-announcer-plugin:build
./gradlew :plugins:arena-announcer-plugin:deployToServer
./gradlew :plugins:arena-announcer-plugin:buildSoundPacks
```
