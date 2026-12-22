# PaintballAutoJoin

On login, wait for Geyser and RP Engine to finish loading, run `/pb join <arena>` as the player, then `/pb start <arena>` when auto-start is on.

The join runs only from the login event. `/pb leave` and `/mv tp` are left alone.

When auto-restart is on, a finished match that returns players to the lobby starts the next round after `restart-delay-ticks`. The plugin waits until RPE Paintball reports the arena Ready (not Starting, In Game, or Ending) with at least one person still there. Bots do not count. An empty lobby, `enabled: false`, `auto-restart: false`, `/pbaj reload`, and plugin disable cancel a pending start. A lobby that has not played a match yet is left to auto-start, so `auto-start: false` still waits for an op.

RPE Paintball (`/pb`) and Multiverse-Core (`/mv tp`) are soft dependencies. The plugin still enables when they are not installed. `/pb start` is a no-op when a match is already running. Players who lack `paintball.start` get that permission only for the start command.

## Commands

| Command | Description | Permission |
|---------|-------------|------------|
| `/pbaj reload` | Reload `config.yml` without restarting | `paintballautojoin.admin` (default: op) |
| `/paintballautojoin reload` | Same as `/pbaj reload` | `paintballautojoin.admin` (default: op) |

## Permissions

| Permission | Default | Effect |
|------------|---------|--------|
| `paintballautojoin.admin` | op | Reload the config |
| `paintballautojoin.skip` | false | Do not auto-join this player |

## Configuration

`plugins/PaintballAutoJoin/config.yml`:

| Key | Default | Meaning |
|-----|---------|---------|
| `enabled` | `true` | Turn auto-join off without removing the jar |
| `arena` | `lasertag` | Arena passed to `/pb join` and `/pb start` |
| `world` | `lasertag-test` | World the player must land in |
| `join-delay-ticks` | `70` | Wait after login (70 ticks = 3.5s) so Bedrock resource packs load |
| `start-delay-ticks` | `20` | Wait after `/pb join` before `/pb start` |
| `auto-start` | `true` | `false` joins the lobby and does not start a match |
| `auto-restart` | `true` | After a match, start the next round when the lobby is Ready |
| `restart-delay-ticks` | `200` | Wait after returning to the lobby (200 ticks = 10s) before `/pb start` |

Delays below 1 tick are treated as 1 tick. Existing configs that omit `auto-restart` and `restart-delay-ticks` pick up those defaults.

If `/pb join` does not move the player into `world`, the plugin runs `mv tp <player> <world>` from the console and tries the join once more. A second miss is logged and dropped.

## Building

```bash
./gradlew :plugins:paintball-autojoin-plugin:build

# Build and copy to server/plugins/
./gradlew :plugins:paintball-autojoin-plugin:deployToServer
```
