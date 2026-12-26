# Rootless Podman deploy (mc-dev)

This is the Quadlet deploy for the Debian VPS. It runs
`ghcr.io/kevintcoughlin/minecraft-server` as the system user `mc` (nologin,
lingering on). Copy this directory to `~mc/deploy` and install from there.
The same user can also run the Bedrock Dedicated Server sidecar
`minecraft-bedrock` beside the active Paper world.

Host hardening, the idle reboot, and off-box backups already live in [`ops/`](../ops/README.md).
This tree does not duplicate them.

`scripts/deploy.sh` is a separate rsync helper for a non-container checkout.
It is not this directory.

## Layout

| Path | Installed to | What |
|---|---|---|
| `quadlet/minecraft-dev.container` | `~/.config/containers/systemd/` | Dev world Quadlet. `mc-server-update` rewrites its single `Image=` line. |
| `quadlet/minecraft-dad.container` | same | Swap-only partner. Image is pinned by hand. |
| `quadlet/minecraft-bedrock.container` | same | Bedrock Dedicated Server sidecar. Stays up across Paper world swaps. |
| `quadlet/minecraft-*.container.d/10-world.conf` | same | Start only the active world after boot. The sidecar has no drop-in. |
| `bedrock/bedrock.env.example` | `~/.config/minecraft-bedrock/bedrock.env` | Sidecar host values. Copy the template. Do not commit the copy. |
| `systemd/*.service`, `*.timer` | `~/.config/systemd/user/` | Backup, image update, image prune, DeathBanPro update, Chunky idle, restore test. |
| `bin/` | `~/.local/bin/` | Maintenance scripts. `mc-lib.sh` stays mode `0644`. |
| `world/*.env.example` | `~/.config/mc-world/<name>.env` | Per-world settings. Copy the templates. Do not commit the copies. |
| `host/mc` | `/usr/local/bin/mc` | Root admin kit (`mc status`, `mc world`, …). |
| `host/update-motd.d/50-mc-dev` | `/etc/update-motd.d/50-mc-dev` | Login banner. |

`ops/bootstrap-host.sh` installs `mc-players`, `mc-bds-players`, `mc-rcon`, `as-mc`, and the idle-reboot timer when user `mc` exists. Those commands are what the scripts in `bin/` call. `mc-rcon` sends the remaining words as one command (`save-all flush`, `chunky world <id>`) and refuses an env file that is group or world readable. `mc-bds-players` asks the sidecar for `list` and fails closed when the count cannot be read.

## What stays in `ops/`

The VPS `~/deploy/host/` tree also had copies of the idle-reboot units, the unattended-upgrades drop-in, and an R2-only uploader. The copies in this repo are the ones to install:

| VPS file | Use instead |
|---|---|
| `host/sbin/mc-reboot-if-idle` and its timer | [`ops/reboot/`](../ops/README.md#idle-reboot). The timer lists 02:15, 02:35, 02:55, and 03:15 PT. A `02..03:15/20` range also fires at 03:35 and 03:55. |
| `host/52unattended-upgrades-local` | [`ops/apt/52unattended-upgrades-local`](../ops/apt/52unattended-upgrades-local). `Automatic-Reboot` stays false. |
| `bin/mc-r2-upload`, `mc-r2-restore-test`, and `mc-r2-upload.timer` | [`ops/offsite/`](../ops/offsite/README.md). Disable a leftover `mc-r2-upload.timer`. `mc offsite` runs `mc-offsite`. |
| `bin/mc-rcon`, `bin/mc-players` | [`ops/reboot/mc-rcon`](../ops/reboot/mc-rcon) and [`mc-players`](../ops/reboot/mc-players). |

`mc-offsite` pins `MC_WORLD=dev` so a swap does not upload the other world's archives. Set `MC_OFFSITE_FOLLOW_WORLD=1` to follow the active world.

## Rebuild

Run [`ops/bootstrap-host.sh`](../ops/README.md) first. Then, as root:

```bash
apt install podman uidmap passt slirp4netns fuse-overlayfs dbus-user-session jq zstd curl mcrcon
useradd --system --create-home --home-dir /home/mc --shell /usr/sbin/nologin mc
usermod --add-subuids 100000-165535 --add-subgids 100000-165535 mc
loginctl enable-linger mc
install -d -o mc -g mc /home/mc/deploy
cp -a deploy/. /home/mc/deploy/
chown -R mc:mc /home/mc/deploy
```

As `mc` (`as-mc` sets `XDG_RUNTIME_DIR` and `DBUS_SESSION_BUS_ADDRESS`):

```bash
mkdir -p ~/.local/bin ~/.config/systemd/user ~/.config/containers/systemd \
    ~/.config/minecraft-dev ~/.config/minecraft-bedrock ~/.config/mc-world \
    ~/.local/state/mc-world \
    ~/minecraft-dev/data/plugins ~/minecraft-bedrock/data \
    ~/backups/minecraft ~/backups/minecraft-dad
install -m 0755 ~/deploy/bin/* ~/.local/bin/
chmod 644 ~/.local/bin/mc-lib.sh
cp ~/deploy/systemd/* ~/.config/systemd/user/
cp ~/deploy/quadlet/minecraft-dev.container ~/deploy/quadlet/minecraft-dad.container \
    ~/deploy/quadlet/minecraft-bedrock.container \
    ~/.config/containers/systemd/
cp -a ~/deploy/quadlet/minecraft-dev.container.d ~/deploy/quadlet/minecraft-dad.container.d \
    ~/.config/containers/systemd/
for f in ~/deploy/world/*.env.example; do
    cp "$f" ~/.config/mc-world/"$(basename "$f" .example)"
done
echo dev > ~/.local/state/mc-world/active
umask 077
printf 'RCON_PASSWORD=%s\n' "$(head -c 32 /dev/urandom | base64 | tr -dc A-Za-z0-9 | head -c 32)" \
    > ~/.config/minecraft-dev/rcon.env
cp ~/deploy/bedrock/bedrock.env.example ~/.config/minecraft-bedrock/bedrock.env
chmod 600 ~/.config/minecraft-bedrock/bedrock.env
systemctl --user daemon-reload
systemctl --user enable --now mc-server-update.timer mc-plugin-update.timer \
    mc-backup.timer mc-chunky-idle.timer mc-restore-test.timer mc-image-prune.timer
```

As root, install the admin kit and the login banner:

```bash
install -m 0755 deploy/host/mc /usr/local/bin/mc
install -m 0755 deploy/host/update-motd.d/50-mc-dev /etc/update-motd.d/50-mc-dev
```

`mc-players` and `mc-rcon` come from `ops/bootstrap-host.sh`, not from `deploy/bin/`.

Seed `server.properties` before the first start. The image entrypoint only writes defaults when the file is missing.

```bash
podman run --rm --entrypoint cat ghcr.io/kevintcoughlin/minecraft-server:main \
    /opt/minecraft/defaults/server.properties > ~/minecraft-dev/data/server.properties
```

Then set `motd`, `white-list=true`, `enforce-whitelist=true`, `view-distance=8`, `simulation-distance=6`, `difficulty=normal`, `online-mode=true`, `level-name=world`, and `enable-rcon=true`. Mode `0600`. The entrypoint writes `rcon.password` from `RCON_PASSWORD`.

Bedrock is Geyser plus Floodgate, which are not in the dev image. Put both Spigot jars in `~/minecraft-dev/data/plugins/`.

- **Geyser: 2.12.2 build 1352**, from `https://download.geysermc.org/v2/projects/geyser/versions/2.12.2/builds/1352/downloads/spigot`. Its SHA-256 is `8f680aa87cd4fb4e8f8369584e32709610b0351cda5d094d71ec9f05a0c77829`. Do not take the latest build: Geyser 2.13.0 [joins as a Java 26.4.1 client](https://geysermc.org/wiki/geyser/supported-versions/), which a Paper 26.3 server refuses unless ViaVersion is installed. Move this pin together with Paper.
- **Floodgate:** `https://download.geysermc.org/v2/projects/floodgate/versions/latest/builds/latest`. Check `.downloads.spigot.sha256`.

After the first start, set `auth-type: floodgate` in `plugins/Geyser-Spigot/config.yml`. Geyser's NetherNet transport needs both `19132/tcp` and `19132/udp` in nftables. The firewall in `ops/firewall/nftables.conf` allows both.

Start with `systemctl --user start minecraft-dev`. The Quadlet's `WantedBy=default.target` starts the active world at boot via lingering.

The dev Quadlet sets `DefaultDependencies=false`. On the reference host, `networking.service` fails because eth0 is configured twice, so `network-online.target` is never reached and Quadlet would otherwise wait 90 seconds.

DeathBanPro: `mc-plugin-update --now` once Chunky and the world are in place, or wait for the timer.

## Players

Whitelist and op are by UUID. A Bedrock player through Floodgate is named `.<Gamertag>` (spaces become `_`). The UUID is `00000000-0000-0000-XXXX-XXXXXXXXXXXX`, built from the hex XUID (`curl https://api.geysermc.org/v2/xbox/xuid/<gamertag>`). Add that UUID with `mc-rcon fwhitelist add <uuid>`. `op <name>` needs a profile lookup that fails for a Bedrock player who has not been seen; write `ops.json` while the server is stopped. Java players use `mc-rcon whitelist add <name>` and `mc-rcon op <name>`.

Do not put gamertags, XUIDs, or UUIDs in this repo. `whitelist.json` and `ops.json` stay on the host.

Ops have `deathban.bypass` in DeathBanPro's defaults, so ops are not death-banned.

## Operations

- Status: `mc status`. Logs: `mc logs`. The system user cannot read its own journal; as root, `journalctl _UID=$(id -u mc) -u minecraft-dev`. The data dir also has `logs/latest.log`.
- Players: `mc-players` prints `humans=N`. Exit 1 means unknown, which every job treats as busy.
- Console: `mc rcon <command>`. RCON listens on `127.0.0.1:25575` only.
- Image updates: `mc-server-update [--dry-run|--now]`. Timer 04:15–07:55 PT every 20 minutes. Pulls `:main`, requires `org.opencontainers.image.revision` with every check run green, skips a commit message containing `[skip deploy]` or `[manual]`, requires `humans=0`, takes a `pre-update` backup, rewrites `Image=` to `repo:sha-<7>@digest`, and restarts. Every image it deploys keeps a local `repo:sha-<7>` tag, so the previous one can be started again without the registry. Healthy means the unit is active, RCON answers, and `Done (...)! For help` is in a `latest.log` written after the restart. Failure restores `~/.local/state/mc-server-update/minecraft-dev.container.prev` and records the image in `~/.local/state/mc-server-update/failed`: the same image is not tried again that day (PT), so a bad image costs one rollout and one `pre-update` backup per morning instead of one every 20 minutes. `--now` tries it again at once; a new image is not held back.
- Image prune: `mc image-prune` (`mc-image-prune [--dry-run]`). Sundays at 08:30 PT (`Persistent=true`, up to 10 minutes of jitter), after the 02:15-07:55 PT reboot, backup, and update window. It takes the shared maintenance lock and exits 0 if another job holds it. It removes each dangling (untagged) image that no container uses with its own `podman image rm`, except the rollback image, which is dangling when it was deployed before `mc-server-update` tagged every image; a blanket `podman image prune` would delete it. A tagged image is deleted only when no container uses it (running or stopped), nothing under `~/.config/containers/systemd/` references it (the stopped `minecraft-dad` Quadlet keeps its image), it is not a `localhost/*` build, and it was created more than 14 days (336h) ago. One rollback image per repository is kept: the unused image named by `~/.local/state/mc-server-update/*.prev` when that file points at one, otherwise the newest image of that repository that no container or Quadlet references, and only if the repository still has an image in use. `--dry-run` prints each image and the space it would free, and deletes nothing. This is separate from `mc-server-update` so a rollout does not delete the image it might roll back to.
- DeathBanPro: `mc-plugin-update [--dry-run|--now]`. The timer starts at 04:05 PT so it does not share a minute with the image updater. The script's own window is 04:15–07:55 PT, so the 04:05 pass exits until the next one. Newest non-draft release, including prereleases. The sha256 comes from the release asset digest, or from a checksums asset when the release has one. Same sha256 as the installed jar skips the restart. The old jar is stashed. The log must contain `Enabling DeathBanPro v<version>` and no enable error, or the old jar is restored.
- The image copies its baked jars into `/data/plugins` on every start: the first-party plugins, RPEngine built from `KevinTCoughlin/rp-engine` `4b3c1ca` (version string 0.3.8, including the DialogDatapack fix in `2d07dfc`), and RPE Paintball built from `KevinTCoughlin/rpe-paintball` `5eb1d0d` (version string 0.5.2). An older `RPEngine-*.jar`, `rp-engine-*.jar`, or `RPE-paintball-*.jar` (and a hand-named `RPEPaintball.jar`) is removed so Paper does not load two copies. Plugin data directories, including RPEngine config and RPE Paintball arenas, are not replaced. Other jars (DeathBanPro, Geyser, Floodgate, Chunky) are left alone. Deleting a baked jar does not stick. To keep a baked plugin off, set `DISABLED_PLUGINS` on the dev Quadlet (`Environment=DISABLED_PLUGINS=blackjack`). Names are comma or space separated and case-insensitive: a plugin name (`BlackjackPlugin`, `blackjack`, `RPEngine`, `RPE-paintball`) or a jar basename (`blackjack-plugin-1.0.0.jar`). The entrypoint skips that jar and moves a previously copied copy to `plugins/.disabled/`. A symlink at that name is removed and not followed, so a `plugins/blackjack-plugin-1.0.0.jar` link to `/dev/null` is not a way to keep Blackjack off: the next start replaces the link with the jar unless `DISABLED_PLUGINS` names it. Jars the image does not bundle are not moved. A name that matches nothing is logged and the container still starts. `BUNDLED_PLUGINS=0` only changes the Paper 26.4 boot check; the dev image still copies every baked jar. The dad image is a different entrypoint and does not read this variable.
- Backups: `mc-backup [--tag NAME]`. Timer daily at 03:30 PT (`Persistent=true`, up to 10 minutes of jitter). Pauses Chunky, then `save-off`, `save-all flush`, a zstd tar of `/data` excluding cache, libraries, versions, logs, and dumps, then `save-on`. The archive must read back and contain `level.dat`; if not, it is deleted and the run fails. The newest seven archives are kept per prefix (`MC_BACKUP_KEEP`, a whole number of at least 1), counting only that prefix's own `<prefix>-YYYYmmdd-HHMMSS.tar.zst` names. After that, every successful run (including the daily timer) keeps the newest three `pre-*.tar.zst` archives overall (`MC_BACKUP_PRE_KEEP`, default 3, a whole number of at least 0), newest mtime first, counting names such as `pre-update-*`, `pre-plugin-*`, and one-off `pre-swap-*`. `daily-*` and other non-`pre-*` names are not part of that cap. `MC_BACKUP_PRE_KEEP=0` skips the cap. A negative or a word is refused. Chunky stays paused until `mc-chunky-idle` sees the lock drop and `humans=0`.
- Restore a local archive: stop the unit, move the data dir aside, `mkdir` it, `tar --zstd -xf <archive> -C <data-dir>`, then start. Paper re-downloads its caches.
- One flock, `~/.local/state/minecraft-dev/maintenance.lock`, is shared by the update, backup, image prune, offsite pick, world swap, and idle reboot. `mc-chunky-idle` checks the lock and does not hold it.
- `mc-restore-test` runs monthly on the 1st at 03:50 PT. It extracts the newest backup into a scratch directory and checks `level.dat`, region files, whitelist/ops JSON, and plugin jars. It does not touch the live world. The result is `~/.local/state/mc-restore-test/last`.

Paper's build number moves with the image. The Quadlet's `Image=` line is the pin `mc-server-update` last wrote; the script replaces it.

## Chunk pre-generation

Chunky is installed by hand into `~/minecraft-dev/data/plugins/` (Hangar `pop4959/Chunky`). The reference host used `Chunky-Paper-1.5.66.jar`, sha256 `a2c7877eaacf52605f5d2b08000656fbc43f7bec1eaf6ef9e71b6b9103a9c14f`. Neither the image entrypoint nor `mc-plugin-update` touches it. Set `continue-on-restart: true` so a backup, an update, or an idle reboot does not drop the task.

`mc-chunky-idle` pauses when `humans>0` or the maintenance lock is held, and continues when the server is idle. After the overworld task completes it starts the nether once (circle, radius 1000, nether spawn). Completion is read from `plugins/Chunky/tasks.log` (`completed world=minecraft:overworld`), with a fallback to `Task finished for ...` in `latest.log`. `chunky progress` says "No tasks" both before any work and after a task ends, so it is not the handoff signal. When both worlds are done the script writes `pregen-done` and stays quiet.

The timer is dev-only (`MC_CHUNKY=1` in `dev.env`). It runs every minute, and 30 seconds after boot.

## Two worlds, one at a time

The reference host has 4 GB of RAM. Each server uses a 2G heap and the same ports (`25565`, `19132` tcp and udp, RCON `127.0.0.1:25575`), so exactly one world runs.

| World | Unit | Data | Image |
|---|---|---|---|
| `dev` (default) | `minecraft-dev.service` | `~/minecraft-dev/data` | `ghcr.io/kevintcoughlin/minecraft-server`, updated by `mc-server-update` |
| `dad` | `minecraft-dad.service` | `~/minecraft-dad/data` | `ghcr.io/kevintcoughlin/mc-dad-server`, pinned in the Quadlet |

`dad` is a separate image (Paper, Geyser, Floodgate, Parkour, WorldEdit, Multiverse-Core). Its world is generated on first start. It uses the same `rcon.env` as dev. Backups go to `~/backups/minecraft-dad` and exclude `server.jar` and `app-cds.jsa`; restore those by re-seeding the image. Chunky and the updaters are dev-only and exit quietly while dad is active.

```bash
mc world                 # active world, units, sizes, last swaps
mc world dad             # swap to dad (alias: mc swap dad)
mc world dev             # swap back
mc world --dry-run dad   # check preconditions only
```

A swap refuses unless `humans=0` (unknown counts as busy, exit 3) and refuses while another job holds the flock (exit 75). It backs up the current world (`pre-swap-*`), stops it, writes `~/.local/state/mc-world/active`, starts the other unit, and waits until the unit is active, RCON answers, and the log shows `Done (`. If the new world is not healthy it stops that unit and starts the previous one. A swap does not move world data.

Both Quadlets are `WantedBy=default.target`. Each has an `ExecCondition` on the active file, so a reboot starts only the active world. A missing state file means dev.

Seed dad from its pinned image, then copy whitelist and ops from dev and set view-distance and simulation-distance:

```bash
IMG=$(sed -n 's/^Image=//p' ~/.config/containers/systemd/minecraft-dad.container)
mkdir -p ~/minecraft-dad/data
podman run --rm --userns=keep-id:uid=1000,gid=1000 --entrypoint cp \
    -v ~/minecraft-dad/data:/seed "$IMG" -a /minecraft/. /seed/
```

The dad image exits 143 after a graceful SIGTERM. The Quadlet sets `SuccessExitStatus=143`. To bump dad's image, edit the `Image=` line while dev is active. The jar in `~/minecraft-dad/data` is a copy, so also re-seed `server.jar`, `app-cds.jsa`, `libraries`, `versions`, and `plugins/*.jar` from the new image. The swap refuses to start the target while a Paper `minecraft-dev` or `minecraft-dad` container is still running. A running `minecraft-bedrock` sidecar is ignored: it uses ports `19133` and `19140-19155`, not the Paper ports.

## Bedrock Dedicated Server sidecar

`minecraft-bedrock` is a second server, not a Geyser frontend. It runs
`docker.io/itzg/minecraft-bedrock-server` with NetherNet. The verified
BDS build is recorded in [`docs/bedrock-dedicated.md`](../docs/bedrock-dedicated.md).
Paper and Geyser stay on `25565` and `19132`. Pack install and RAM notes
are in that same document.

Fill `~/.config/minecraft-bedrock/bedrock.env` before the first start.
The Quadlet defaults `DIFFICULTY=peaceful`. `ALLOW_LIST=true` with an empty
`ALLOW_LIST_USERS` refuses every join.
Set `SERVER_PUBLIC_IP` or prefix `SERVER_UDP_PORTS` with the public IPv4
when clients are not on the host network. Mode `0600`. Do not commit that
file, gamertags, or XUIDs.

The firewall must allow `19133/tcp`, `19133/udp`, and `19140-19155/udp`.
Apply it with [`ops/bootstrap-host.sh`](../ops/README.md) and the same
five-minute `fw-revert` confirm as any other nftables change.

```bash
systemctl --user daemon-reload
systemctl --user enable --now minecraft-bedrock
```

The Quadlet sets `MemoryMax=800M`, `--memory=768m`, and `--oom-score-adj=600`
so the sidecar yields before Paper (`500`). `CPUQuota=100%`. Health is a
bash TCP open of `19133` because the image has no `nc`.

`mc-backup` still archives only the active Paper data directory. Stop
`minecraft-bedrock` and copy `~/minecraft-bedrock/data` if you need a BDS
archive.

## Off-box backups

Install [`ops/offsite`](../ops/offsite/README.md). The timer is 03:45 PT, after `mc-backup` and before the update window. Credentials stay in `~/.config/mc-offsite/` mode `0600`. There is no `rclone.conf` and no R2 token in this repo.

`mc-offsite-recv verify latest` on an SSH receiver checks an archive without touching the live world. The R2 target can re-download and hash the object when `OFFSITE_VERIFY_DOWNLOAD=1`.

## Xbox console joins

Consoles cannot add a server by address. `MCXboxBroadcast` (a Geyser extension) broadcasts a joinable session from a dedicated Microsoft account. Use an account that is not a personal one. The device code shows up in `mc logs`. Tokens land in `plugins/Geyser-Spigot/extensions/mcxboxbroadcast/` and are included in backups. Do not commit that directory.

## Files that must not be committed

- `~/.config/minecraft-dev/rcon.env` and any copy of it
- `~/.config/minecraft-bedrock/bedrock.env` and any copy of it
- `~/.config/mc-offsite/offsite.env`, `r2.env`, keys, `known_hosts`, and the passphrase file
- `~/.config/mc-world/*.env` after you copy the templates (the `*.env.example` files are the tracked copies)
- whitelist, ops, usercache, ban lists, Bedrock allow lists, gamertags, and XUIDs
- backup archives, world saves, `.mcaddon` / `.mcpack` files, and the MCXboxBroadcast token cache

`deploy/world/*.env` and `deploy/bedrock/*.env` are gitignored. `tests/deploy.sh` checks that, and checks that the tracked deploy files contain no password assignment, private key, or non-loopback address.
