# Bedrock Dedicated Server sidecar

The Paper worlds on mc-dev already accept Bedrock clients through Geyser on
`19132`. This document is the separate Bedrock Dedicated Server (BDS) that
runs beside that Paper process. It is `minecraft-bedrock`: its own Quadlet,
data directory, ports, and allow list. Paper plugins, Geyser, and Floodgate
do not apply to it.

BDS 1.26.60 and later dropped RakNet. The verified image is
`docker.io/itzg/minecraft-bedrock-server` with BDS `1.26.71.1` and
`TRANSPORT=nethernet`. Clients open TCP `19133` for signaling, then one UDP
port in `19140-19155` for gameplay. UDP `19133` stays published for leftover
RakNet probes. Geyser keeps `19132`.

The Quadlet, env template, and install steps live in [`deploy/`](../deploy/README.md#bedrock-dedicated-server-sidecar).
The host firewall rules are in [`ops/firewall/nftables.conf`](../ops/firewall/nftables.conf).

## Ports

| Port | Role |
|---|---|
| `19133/tcp` | NetherNet signaling (`SERVER_PORT`) |
| `19133/udp` | Legacy RakNet, unused by NetherNet |
| `19140-19155/udp` | NetherNet gameplay (`SERVER_UDP_PORTS`) |
| `19132/tcp` and `19132/udp` | Geyser on the Paper world, unchanged |
| `25565/tcp` | Paper Java Edition, unchanged |

`SERVER_PORT_V6=19134` is set for the image. NetherNet signaling is dual-stack
on `SERVER_PORT`, so `19134` is not published.

Rootless Podman and NAT hide the host address from BDS. Set `SERVER_PUBLIC_IP`
in `bedrock.env`, or prefix `SERVER_UDP_PORTS` with that IPv4
(`A.B.C.D:19140-19155:19140-19155`). A hostname in that field fails. The
placeholder `<public_ip>` asks the image to look the address up at start.

## Allow list and operators

`ALLOW_LIST=true` and an empty list refuse every join. Put
`gamertag:xuid` pairs in `ALLOW_LIST_USERS` and gamertags or XUIDs in `OPS`.
Those values stay in `~/.config/minecraft-bedrock/bedrock.env` mode `0600`.
Do not commit gamertags, XUIDs, or a filled-in env file.

## Difficulty

`DIFFICULTY=peaceful` is the recommended default, including for Pokémon
add-ons such as SERP Pokédrock. Peaceful turns off vanilla nighttime
hostile mobs (zombies, skeletons, creepers, spiders, phantoms). Pokémon
spawns stay active, and the day/night cycle still runs, so night spawns
and evolutions still work. The Quadlet sets this value. `bedrock.env` can
override it.

## Behavior packs and resource packs

Do not commit `.mcaddon` or `.mcpack` files. Copy them onto the host, then
install from the data directory `~/minecraft-bedrock/data`.

An `.mcaddon` is a zip. It usually contains a behavior pack (`data/` or a
folder with `manifest.json`) and sometimes a resource pack. An `.mcpack` is
a zip of one pack.

1. Stop the unit: `systemctl --user stop minecraft-bedrock`.
2. Unpack each archive into a new folder. Use the pack UUID from
   `manifest.json` as the folder name.
3. Put behavior packs in `behavior_packs/<uuid>/` and resource packs in
   `resource_packs/<uuid>/`. Each folder must contain `manifest.json` at
   its root.
4. Register every pack on the world. `LEVEL_NAME` is the `LEVEL_NAME` value
   from `bedrock.env` (the example uses `BedrockLevel`):

   `worlds/<LEVEL_NAME>/world_behavior_packs.json`
   `worlds/<LEVEL_NAME>/world_resource_packs.json`

   Each file is a JSON array. `pack_id` is the manifest UUID. `version` is
   the manifest version as three integers:

   ```json
   [
     {
       "pack_id": "00000000-0000-0000-0000-000000000000",
       "version": [1, 0, 0]
     }
   ]
   ```

5. Load order is the array order. Later entries override earlier ones when
   two packs touch the same asset. Put a pack that must win at the end of
   the list. Behavior packs and resource packs are separate lists.
6. Start the unit again. `CONTENT_LOG_FILE_ENABLED=true` writes pack errors
   under the data directory; read those logs if a pack does not apply.

`TEXTUREPACK_REQUIRED=true` (`texturepack-required`) makes the client
download the world resource packs on join. A player who declines is
disconnected. Behavior packs stay on the server.

The image can also unpack an archive at start when `MC_PACK` points at a
path inside the container. Manual install plus the two JSON files is the
path this host uses, so a restart does not depend on a bind-mounted archive.

## Memory beside Paper

The reference host has 4 vCPU and about 3.8 GiB of RAM. Paper is capped at
3g with `oom-score-adj=500`. The sidecar is capped at 768m
(`MemoryMax=800M`) with `oom-score-adj=600`, so the kernel prefers to kill
BDS before Paper if the host runs out of memory. `CPUQuota=100%` keeps BDS
to one CPU.

Watch both containers:

```bash
podman stats --no-stream minecraft-dev minecraft-bedrock
free -h
```

`mc status` prints the sidecar unit state next to the active Paper world.

## What Paper jobs do with this sidecar

`mc-world` swaps `minecraft-dev` and `minecraft-dad`. Those two share ports
and RAM, so a swap still requires the other Paper container to be stopped.
A running `minecraft-bedrock` is ignored by that check: it uses other ports
and is meant to stay up.

`mc-backup` archives the active Paper data directory only. It does not
read or pause the BDS world. Copy `~/minecraft-bedrock/data` separately if
you need a BDS backup; stop the unit first so the world is not mid-write.

`mc-reboot-if-idle` still requires the Paper player count to be zero. When
`minecraft-bedrock` is active it also asks BDS for `list` through
`send-command`. Players online, or a count that cannot be read, skip the
reboot.
