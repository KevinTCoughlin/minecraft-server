# Announcer sound packs

`./gradlew :plugins:arena-announcer-plugin:buildSoundPacks` reads one folder per pack and writes both client archives into `plugins/arena-announcer-plugin/build/sound-packs/`.

```
packs/
  source/
    first_blood.ogg
    double_kill.ogg
  ut/
    first_blood.ogg
  quake/
    hit.ogg
```

The folder name is the pack id (`source`, `ut`, `quake`, or any name you add under `packs:` in `config.yml`). The file name, without `.ogg`, is the cue id. Cue ids are `hit`, `first_blood`, `double_kill`, `triple_kill`, `multi_kill`, `ultra_kill`, `monster_kill`, `killing_spree`, `rampage`, `dominating`, `unstoppable`, `godlike`, `shutdown`, `match_start`, `match_victory`, `match_champion`, `match_draw`, `flag_taken`, `flag_dropped`, `flag_returned`, and `flag_capture`.

Ogg files are not committed. Drop them in these folders locally, then run the task.

## Output

| File | What it is |
| --- | --- |
| `announcer-java.zip` | Java resource pack. `assets/announcer/sounds.json` maps `source.first_blood` to `announcer:source/first_blood`, which is the sound id `announcer:source.first_blood`. |
| `announcer-java.zip.sha1` | Lowercase SHA-1 of that zip. Minecraft checks this hash. |
| `announcer-bedrock.mcpack` | Bedrock pack. `sounds/sound_definitions.json` defines the same ids, for example `announcer:source.first_blood`. |
| `announcer-bedrock.mcpack.sha1` | Lowercase SHA-1 of the mcpack. |

Every pack is in both archives. `/announcer pack ut` only changes which id the server plays, so a player who already has the archive does not reconnect.

## Install

Copy the two archives into the plugin folder after the server has created it (`plugins/ArenaAnnouncer/`):

- `announcer-java.zip` for Java. Set `resource-pack.url` and `resource-pack.sha1` to a public URL (R2, GitHub Releases, or any CDN), or set `resource-pack.embedded.enabled: true` and a `public-url` the client can reach. The embedded server is off unless you turn it on, and it stays off when `resource-pack.url` is set. Java delivery uses Paper's configuration-phase `sendResourcePacks` with `replace: false`, so this pack stacks on top of any other server pack.
- `announcer-bedrock.mcpack` for Geyser. When Geyser-Spigot is installed, ArenaAnnouncer registers that file on `GeyserDefineResourcePacksEvent`. A Java-only server skips that step. The file has to be in place before the server starts, because Geyser loads packs while it is starting.

`default-pack: vanilla` needs none of this. Vanilla cue sounds are Bukkit sounds.
