# PaintballAutoJoin

On login, wait for Geyser and RP Engine to finish loading, run `/pb join <arena>` as the player, then `/pb start <arena>` when auto-start is on.

The join runs only from the login event. `/pb leave` and `/mv tp` are left alone.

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

Delays below 1 tick are treated as 1 tick.

If `/pb join` does not move the player into `world`, the plugin runs `mv tp <player> <world>` from the console and tries the join once more. A second miss is logged and dropped.

## Building

```bash
./gradlew :plugins:paintball-autojoin-plugin:build

# Build and copy to server/plugins/
./gradlew :plugins:paintball-autojoin-plugin:deployToServer
```
