# PaintballAnnouncer

Unreal Tournament, Quake, and Source callouts for RPE Paintball. A hit dings the shooter, a splat can shout "FIRST BLOOD!" or "MONSTER KILL!", a streak climbs from "KILLING SPREE!" to "GODLIKE!", and flags and the match start and end get their own lines.

The sounds are vanilla Minecraft sounds, so Java and Bedrock players hear them with no resource pack. Set `sound-pack: custom` when the `.ogg` files are in the RP Engine pack, then `/pba reload`.

RPE Paintball is a soft dependency (`softdepend: [RPEPaintball]` in `plugin.yml`, the same descriptor the other plugins in this repo use). The server still boots when that plugin is absent. The announcer logs that it is dormant and `/pbannouncer test` still previews a cue. Event classes are loaded from RPE Paintball at runtime (`ai.resourcepack.addons.paintball.api.event` on `cursor/game-event-hooks-888b`). This project does not compile against that repo.

## Commands

| Command | Description | Permission |
|---------|-------------|------------|
| `/pba reload` | Reload `config.yml` without restarting | `paintballannouncer.admin` (default: op) |
| `/pbannouncer reload` | Same as `/pba reload` | `paintballannouncer.admin` (default: op) |
| `/pba test <cue>` | Play one cue to yourself | `paintballannouncer.admin` (default: op) |

Cue ids: `hit`, `hit_lethal`, `first_blood`, `double_kill`, `triple_kill`, `multi_kill`, `ultra_kill`, `monster_kill`, `killing_spree`, `rampage`, `dominating`, `unstoppable`, `godlike`, `shutdown`, `match_start`, `match_victory`, `match_champion`, `match_draw`, `flag_taken`, `flag_dropped`, `flag_returned`, `flag_capture` (`flag_captured` is the same cue).

## Callouts

| Moment | Title |
|--------|--------|
| Hit, human shooter | sound only, higher pitch when the hit is lethal |
| First kill of the match | FIRST BLOOD! |
| 2 / 3 / 4 / 5 / 6+ quick kills | DOUBLE KILL! / TRIPLE KILL! / MULTI KILL! / ULTRA KILL! / MONSTER KILL! |
| Streak 3 / 5 / 7 / 10 / 15 | KILLING SPREE! / RAMPAGE! / DOMINATING! / UNSTOPPABLE! / GODLIKE! |
| Victim was on a streak | SHUTDOWN! |
| Match start | GO! GO! GO! / FIGHT! |
| Team win / free-for-all winner / draw | team WINS! / champion WINS! / DRAW! |
| Flag pickup / drop / return / capture | FLAG TAKEN! / FLAG DROPPED! / FLAG RETURNED! / FLAG CAPTURED! |

The title is the first of first blood, the multi-kill rung, shutdown, then the streak rung. The others share the subtitle. A single kill with no rung is quiet, because the hit beep already played. An abandoned match is quiet.

Bot-versus-bot splats stay off the screen unless `announce-bot-kills` is true. A human killer or a human victim is still announced. The hit beep is never played for a bot shooter. A flag that returns itself, with no actor, is still announced.

Titles use a short fade so they do not sit on the screen. Everyone in the arena world hears a match callout. The hit beep goes only to the shooter.

## Configuration

`plugins/PaintballAnnouncer/config.yml`:

| Key | Default | Meaning |
|-----|---------|---------|
| `enabled` | `true` | Turn callouts off without removing the jar |
| `sound-pack` | `vanilla` | `custom` plays each cue's `custom-sound` key |
| `announce-bot-kills` | `false` | Also announce bot-versus-bot splats and bot flag actions |
| `titles.fade-in-ticks` | `5` | Title fade in. 20 ticks is one second. Capped at 200 |
| `titles.stay-ticks` | `30` | How long the title stays |
| `titles.fade-out-ticks` | `8` | Title fade out |

Each cue under `cues:` has `enabled`, `title`, `subtitle`, `sound` (a Bukkit sound name), `custom-sound`, `volume` (0 to 4), `pitch` (0.5 to 2), and `color`. `hit` also has `lethal-pitch`. Set `pack: vanilla` or `pack: custom` on one cue to override `sound-pack`. A blank custom key falls back to the vanilla sound.

Placeholders: `{killer}`, `{victim}`, `{actor}`, `{team}`, `{champion}`, `{flag}`, `{weapon}`, `{mode}`.

Custom keys shipped in the default file include `announcer:quake.hit_beep`, `announcer:ut.first_blood`, and `announcer:source.round_start`.

## Building

```bash
./gradlew :plugins:paintball-announcer-plugin:build

# Build and copy to server/plugins/
./gradlew :plugins:paintball-announcer-plugin:deployToServer
```
