# Off-box backups (`mc-offsite`)

`mc-backup` keeps local archives. `mc-offsite` copies the newest `daily-*.tar.zst` to a second place every night, so losing the VPS does not lose the world. One script, three targets, picked in a config file:

| `OFFSITE_TARGET` | What it does | Cost |
|---|---|---|
| `none` (default) | Logs one line and exits 0. Safe to ship enabled. | free |
| `ssh` | Streams the archive to a second host you own that runs `mc-offsite-recv`. | free (uses spare disk) |
| `r2` | Uploads to a Cloudflare R2 bucket (any S3-compatible bucket works) through rclone. | free tier, see below |

Both real targets verify the checksum, keep N daily and M weekly copies, and refuse to upload when space or quota guards say no. It runs as the rootless `mc` user, picks the archive under the shared maintenance lock (hardlinks it so a local prune cannot remove it mid-upload), then uploads without the lock so it never blocks an update window.

This replaces the older `mc-r2-upload` timer. That script is not in this repo, and the upstreamed Quadlet deploy does not add it back. On a host that still has it, disable it (`systemctl --user disable --now mc-r2-upload.timer`). The R2 target uses the same bucket layout (`daily/`, `weekly/`, `.sha256` sidecars), so existing objects keep working. The last result is `~/.local/state/mc-offsite/last` (`mc-offsite --status`). `deploy/host/mc` prints that file from `mc status`. `mc offsite` runs an upload now; `mc r2-upload` is the same command.

Upstream retention defaults are **7 daily and 4 weekly** (`OFFSITE_DAILY_KEEP` / `OFFSITE_WEEKLY_KEEP`). A small receiver should use fewer. `setup-receiver.sh` defaults to **3 daily and 2 weekly**.

## Install on the Minecraft box

```bash
# as root, from ops/offsite in a checkout of this repo
install -m 0755 -o root -g root bin/mc-offsite bin/mc-lib.sh /home/mc/.local/bin/
install -m 0644 -o mc -g mc systemd/mc-offsite.service systemd/mc-offsite.timer /home/mc/.config/systemd/user/
install -d -m 0700 -o mc -g mc /home/mc/.config/mc-offsite
install -m 0600 -o mc -g mc config/offsite.env.example /home/mc/.config/mc-offsite/offsite.env
runuser -u mc -- env XDG_RUNTIME_DIR=/run/user/$(id -u mc) systemctl --user daemon-reload
runuser -u mc -- env XDG_RUNTIME_DIR=/run/user/$(id -u mc) systemctl --user enable --now mc-offsite.timer
```

`mc-lib.sh` must sit next to `mc-offsite`. In this repo that path is a symlink to [`deploy/bin/mc-lib.sh`](../../deploy/bin/mc-lib.sh), the world-aware library the backup and update jobs use. `install` copies the file it points at. Both installed copies are root-owned so the game user cannot edit them.

`mc-offsite` sets `MC_WORLD=dev` before it sources the library, and the unit sets the same variable. Offsite copies stay the dev world's `~/backups/minecraft` archives. `MC_OFFSITE_FOLLOW_WORLD=1` follows whichever world is active instead. A backup directory already set in the environment still wins.

The timer fires at 03:45 PT, after `mc-reboot-if-idle` (02:15-03:15) and `mc-backup` (03:30), and before the update window (04:05-07:55). While `OFFSITE_TARGET=none` it only logs "no target configured". `mc-offsite --check` tests the configuration without uploading. `mc-offsite --status` prints the last result.

## Target: SSH to a second host

Needs nothing installed beyond OpenSSH, tar, zstd, and coreutils on both sides. The receiving host gets an unprivileged `mcbackup` user whose only key is locked to the Minecraft box's IP and to one forced command, `mc-offsite-recv`. That command understands four verbs (`status`, `list`, `put`, `verify`). The key gets no shell, no port forwarding, and no way to read archives back or delete anything except by the receiver's own retention.

1. On the Minecraft box, as `mc`, make a dedicated key and pin the receiver's host key:
   ```bash
   ssh-keygen -t ed25519 -N '' -C mc-offsite -f ~/.config/mc-offsite/id_ed25519
   ssh-keyscan -t ed25519 RECEIVER_HOST > ~/.config/mc-offsite/known_hosts
   # compare with: ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub on the receiver
   ```
2. Copy `receiver/` and the `.pub` file to the receiver and run, as root:
   ```bash
   ./setup-receiver.sh --pubkey-file mc-offsite.pub --from-ip SENDER_IP \
       --daily-keep 3 --weekly-keep 2 --min-free-gb 6 --max-total-gb 8
   ```
   Those keep counts are for a small disk. Use 7 and 4 when the receiver has the room. The script creates the user and `/var/backups/mc-offsite`, installs `/usr/local/sbin/mc-offsite-recv` and `/etc/mc-offsite-recv.conf`, and writes the restricted `authorized_keys` line (root-owned, so the user cannot widen it). It never edits sshd's main config.
3. If the receiver's sshd has an `AllowUsers` allowlist, `mcbackup` must be added. Add `--sshd-dropin` and the script writes `/etc/ssh/sshd_config.d/02-mc-offsite.conf` (`AllowUsers mcbackup@SENDER_IP`; separate `AllowUsers` lines add up), runs `sshd -t`, and removes the file if the test fails. It does not reload sshd. Reload with a net so a typo cannot lock you out:
   ```bash
   systemd-run --unit=offsite-revert --on-active=5m /bin/sh -c \
     'rm -f /etc/ssh/sshd_config.d/02-mc-offsite.conf; sshd -t && systemctl reload ssh'
   sshd -t && systemctl reload ssh
   # open a NEW login as your admin user AND test the backup user, then:
   systemctl stop offsite-revert.timer
   ```
4. On the Minecraft box, set in `~/.config/mc-offsite/offsite.env`:
   ```
   OFFSITE_TARGET=ssh
   OFFSITE_SSH_HOST=RECEIVER_HOST
   ```
   and run `mc-offsite --check`, then `mc-offsite`.

Guards, enforced by the receiver (`/etc/mc-offsite-recv.conf`): `MIN_FREE_GB` (never leave less than this free on the disk), `MAX_TOTAL_GB` (cap on archives held), `MAX_ARCHIVE_GB`. A refused upload makes the unit fail with the reason in the journal. Retention is `DAILY_KEEP` newest dailies plus `WEEKLY_KEEP` weeklies; a weekly is a hardlink of a daily taken when the newest weekly is 6 or more days old, so it costs nothing extra until the daily is pruned. Size it as roughly `(DAILY_KEEP + WEEKLY_KEEP)` times the archive size. `OFFSITE_DAILY_KEEP` on the sender applies to the R2 target only.

Verify what the receiver holds, from the receiver as root (sha256, `zstd -t`, scratch extract, `level.dat`, region files; touches only a temp dir):

```bash
mc-offsite-recv verify latest
```

## Target: Cloudflare R2

1. In the Cloudflare dashboard, open **R2 object storage** and enable R2 on the account. Cloudflare asks for a payment method to enable it, even though usage inside the free tier is not charged.
2. **Create bucket**, for example `mc-backups`. Leave it private.
3. **Manage API tokens → Create API token** (R2 token, not a global API key): permission **Object Read & Write**, scope **Apply to specific buckets only → your bucket**. Copy the Access Key ID and Secret Access Key (shown once). The account ID is on the R2 overview page.
4. On the Minecraft box write `~/.config/mc-offsite/r2.env`, mode `0600`, owner `mc` (the script refuses a file readable by group or others). Start from `config/r2.env.example`:
   ```
   R2_ACCOUNT_ID=
   R2_ACCESS_KEY_ID=
   R2_SECRET_ACCESS_KEY=
   R2_BUCKET=mc-backups
   #R2_PREFIX=minecraft
   ```
5. Set `OFFSITE_TARGET=r2` in `offsite.env`, run `mc-offsite --check`, then `mc-offsite`. Needs `rclone` and `jq` (`apt install rclone jq`). Credentials are passed to rclone through environment variables; no rclone config file is written.

Behaviour: the archive goes to `daily/`, a `.sha256` sidecar next to it, and the size is checked on the bucket (`OFFSITE_VERIFY_DOWNLOAD=1` also re-downloads and hashes it; R2 egress is free). A weekly copy is made server-side every 6 or more days. Retention defaults to 7 daily and 4 weekly. `OFFSITE_MAX_GB` (default 10) refuses an upload that would take the bucket past that size.

Retention backstop: also add **Object lifecycle rules** on the bucket, delete after about 8 days for prefix `<prefix>/daily/` and about 30 days for `<prefix>/weekly/`, so a stuck script cannot grow the bucket forever. If you lower retention for the free tier, shorten the daily lifecycle to match.

Cost note: R2 has a free tier (10 GB-month storage, 1M Class A and 10M Class B operations per month, no egress fees). At roughly 1 GB per archive, 3 daily + 2 weekly copies is about 5 GB. The default 7 + 4 is about 11 GB, a little over the free tier, and the 10 GB `OFFSITE_MAX_GB` guard will stop uploads before that. On the free tier set `OFFSITE_DAILY_KEEP=3` and `OFFSITE_WEEKLY_KEEP=2`, or raise `OFFSITE_MAX_GB` when the account is billed for the extra storage. Check Cloudflare's current R2 pricing page before relying on these numbers.

## Encryption (optional, both targets)

`OFFSITE_ENCRYPT=gpg` encrypts each archive with symmetric gpg (AES256) before it leaves the box. Put the passphrase in `~/.config/mc-offsite/passphrase` (mode 0600) and store a copy somewhere that is not the Minecraft box. Without the passphrase the archives are unrecoverable. Names become `*.tar.zst.gpg`; the receiver's `verify` then checks the sha256 only. Recommended for R2 or any host you do not control; skip it for a box you own, since restores stay simpler.

## Restore

```bash
sha256sum -c daily-YYYYMMDD-HHMMSS.tar.zst.sha256
gpg -d daily-YYYYMMDD-HHMMSS.tar.zst.gpg > daily-YYYYMMDD-HHMMSS.tar.zst   # only if encrypted
# stop the server, then unpack into the world data directory, for example:
tar --zstd -xf daily-YYYYMMDD-HHMMSS.tar.zst -C /home/mc/minecraft-dev/data
```

Restore into a scratch directory first.

## Rollback

* Stop uploads: `OFFSITE_TARGET=none` in `offsite.env`, or `systemctl --user disable --now mc-offsite.timer`.
* Remove the receiver: delete `/etc/ssh/sshd_config.d/02-mc-offsite.conf` (then `sshd -t && systemctl reload ssh`), `userdel mcbackup`, and remove `/var/lib/mc-offsite`, `/var/backups/mc-offsite`, `/usr/local/sbin/mc-offsite-recv`, and `/etc/mc-offsite-recv.conf`.
* Cut the uploader off immediately without touching anything else: empty `/var/lib/mc-offsite/.ssh/authorized_keys` on the receiver.

No secrets live in the repo. Keys, `known_hosts`, `offsite.env`, `r2.env`, and the passphrase are created per host.
