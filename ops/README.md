# VPS host bootstrap

`ops/bootstrap-host.sh` reproduces the base-host hardening on the Debian VPS
(mc-dev, RackNerd, Debian 13). It is idempotent: a second run installs a file
only when the contents differ, and it does not reload sshd or fail2ban when
nothing changed.

The script is the host-level piece. It does not install Podman, create the
`mc` user, or deploy Quadlet units.

## What it applies

Run as root from a checkout of this repo:

```bash
sudo ops/bootstrap-host.sh --dry-run   # print the plan; change nothing
sudo ops/bootstrap-host.sh             # apply
```

| Step | Result |
|---|---|
| Packages | `nftables`, `fail2ban`, `unattended-upgrades` |
| Unattended upgrades | Daily package-list update and upgrade. `Automatic-Reboot` is `false`, so a kernel update never reboots the host on its own. |
| fail2ban | `jail.d/50-bantime.conf`: bans start at 1 hour, grow for repeat offenders, and cap at 1 week. The sshd jail allows 5 retries. Debian 13's packaged `jail.d/defaults-debian.conf` already sets the nftables ban action, the systemd backend, and `journalmatch` for `ssh.service`. The script installs `jail.d/51-sshd.conf` only when that packaged file does not. |
| SSH | `sshd_config.d/50-hardening.conf` (X11 off, shorter grace time, `MaxAuthTries 4`, startup limit, client-alive checks). sshd is reloaded, not restarted, and only after `sshd -t` succeeds. |
| SSH pass 2 | `sshd_config.d/01-hardening-pass2.conf` (verbose logging, no SHA-1 MACs, optional `AllowUsers`). Applied by `ops/harden-extra.sh` behind `harden-ssh-revert` for 5 minutes. Confirm from a new session with `--confirm-ssh`. |
| sysctl | `/etc/sysctl.d/90-hardening.conf` (redirects off, syncookies, ptrace scope, BPF JIT hardening) and `/etc/sysctl.d/95-hardening-pass2.conf` (read after it). `kernel.sysrq` and martian logging stay commented. |
| Modules, needrestart, audit | Module blacklist, needrestart in list-only mode, an apt hook that sets `/var/run/reboot-required` without restarting services, and a small audit rule set. |
| Idle reboot | `mc-reboot-if-idle.timer` at 02:15-03:15 PT, only when a reboot is flagged and nobody is online on Paper or on the Bedrock Dedicated Server sidecar. `apt-daily-upgrade.timer` is pinned to 01:20 PT so that window is after package upgrades. |
| nftables | `/etc/nftables.conf`. Inbound policy is drop. Allowed: SSH, Minecraft Java `25565/tcp`, Bedrock/Geyser `19132/udp` and `19132/tcp`, Bedrock Dedicated Server sidecar `19133/tcp`, `19133/udp`, and `19140-19155/udp`. The file replaces only `table inet filter` and does not flush the ruleset, so fail2ban's table is left in place. |

On a fresh image, upgrade the base system once before the first run (`apt-get update && apt-get full-upgrade`). The bootstrap does not full-upgrade on later runs.

Set the hostname and timezone yourself. mc-dev uses hostname `mc-dev` and `America/Los_Angeles`. The script leaves both alone so a re-run cannot rename a different host.

## What it does not change

- SSH login methods. This script does not set `PermitRootLogin`, `PasswordAuthentication`, or the other authentication directives, and it refuses to install a hardening file that does. sshd keeps the first value it reads. Drop-ins in `sshd_config.d` are read in lexical order, so an earlier file that allows only keys wins over a later provider file that still allows passwords. Leaving those directives out of this repo does not keep password login available.
- The SSH port and the firewall rules. Pass 2 does not write either. The firewall step still installs `ops/firewall/nftables.conf` and nothing else.
- Podman, the `mc` user, linger, and Quadlet units. The idle-reboot timer is enabled only when the `mc` user already exists.
- RCON passwords. `mc-rcon` reads `~mc/.config/minecraft-dev/rcon.env` (or `--env-file` / `MC_RCON_ENV`) and refuses a file that is group or world readable. `ops/reboot/rcon.env.example` is the template. Do not commit the filled-in file.
- Off-box backups. See [`ops/offsite/README.md`](offsite/README.md). `mc-offsite` replaces the older `mc-r2-upload` path. The default target is `none`, which logs one line and exits 0.
- Podman Quadlet units, the user timers (backup, image update, DeathBanPro update, Chunky, restore test), and the world swap. Those live in [`deploy/`](../deploy/README.md). This script does not install them.
- The provider console is the way back in if a firewall or sshd change still blocks SSH after the revert timer fires.

## SSH pass 2

`ops/harden-extra.sh` installs the pass-2 files. `ops/bootstrap-host.sh` calls it after the base steps. `--skip-ssh` skips only the sshd drop-in. `--allow-users "root mc"` fills in `AllowUsers`; omit it and that line is left out. The listed names have to exist, one of them has to be the user running the script, and at least one has to have an `authorized_keys` file.

The drop-in is loaded like the firewall:

1. `sshd -t` must accept the file.
2. A transient timer, `harden-ssh-revert`, restores `sshd_config.d` after 5 minutes (`HARDEN_REVERT_AFTER`, minimum 30 seconds).
3. sshd is reloaded, not restarted.
4. From a **new** session, before the timer fires:

```bash
sudo ops/bootstrap-host.sh --confirm-ssh
# or, when AllowUsers was set, repeat the same list:
sudo ops/bootstrap-host.sh --confirm-ssh --allow-users "root mc"
```

`--confirm-ssh` stops the timer only when the installed drop-in matches what this script would write.

## Idle reboot

Unattended upgrades do not reboot the host (`Automatic-Reboot` is `false`). `needrestart-reboot-flag` writes `/var/run/reboot-required` when the kernel or a process that cannot be restarted without disturbing the game servers needs a reboot. It does not restart anything itself.

`mc-reboot-if-idle.timer` then checks at 02:15, 02:35, 02:55, and 03:15 PT. Those are four calendar entries. A range such as `02..03:15/20` also fires at 03:35 and 03:55, on top of `mc-backup` and `mc-offsite`. It reboots only when that flag is set, the shared maintenance lock is free, no SSH session is open, and (when a game service is active) RCON reports zero players. When `minecraft-bedrock` is active, `mc-bds-players` must also report zero. A player count that cannot be read blocks the reboot. `mc-players` calls `mc-rcon`. Debian's `who` includes non-interactive SSH sessions, so an automation login during the window skips the reboot.

Stock `apt-daily-upgrade.timer` runs around 06:00 plus up to 60 minutes, which is **after** 02:15, so a kernel update would wait until the next night. The bootstrap installs `apt-daily-upgrade.timer.d/mc-before-idle-reboot.conf` to pin that timer to 01:20 PT with 5 minutes of jitter. That is before the idle-reboot window and clear of `mc-backup` (03:30), `mc-offsite` (03:45), and the 04:05-07:55 updater window. The reboot script also takes the shared maintenance lock and does nothing when another job holds it. `Persistent=false` on the reboot timer means a missed window does not reboot later in the day.

`kernel.sysrq=0` and martian logging are commented in the pass-2 sysctl file. They are not applied from this repo.

## Firewall changes over SSH

Loading a default-drop ruleset can lock out new SSH sessions while the current one stays up. The script follows this order:

1. Save the current `/etc/nftables.conf` to `/root/mc-host-nftables-before.nft` (and a timestamped copy under `/root/mc-host-backups/`). If the host has no file yet, the saved rules only delete `table inet filter`.
2. Check both the new rules and the saved rules with `nft -c` (syntax only; the kernel ruleset is not changed).
3. Arm a transient timer, then load the new rules:

```bash
systemd-run --unit=fw-revert --on-active=5min \
  --timer-property=AccuracySec=1s \
  /root/mc-host-fw-revert.sh
```

4. Tell you to open a **new** SSH session and stop the timer before it fires.

From that new session:

```bash
sudo systemctl stop fw-revert.timer
# or, which also checks the installed file matches this repo:
sudo ops/bootstrap-host.sh --confirm-firewall
```

`--confirm-firewall` stops the timer only when `/etc/nftables.conf` matches the rules this script would install. It does not stop the timer for a different file.

The timer runs `/root/mc-host-fw-revert.sh`, which copies the saved file back to `/etc/nftables.conf` and loads it. Restoring the file matters: a reboot would otherwise load the new rules after the timer had reverted the live ruleset. If the saved file does not load, the helper removes only `table inet filter` and moves the rejected file to `/root/mc-host-nftables-rejected.nft`. It does not flush the ruleset.

`nftables.service` is enabled and is not restarted. Restarting it runs `ExecStop`, which flushes every table, including fail2ban.

If `/etc/nftables.conf` already matches and `table inet filter` is loaded, the script does not arm a timer.

`MC_FW_REVERT_AFTER` changes the window (`30s`, `5min`, `1h`). Shorter than 30 seconds is rejected. `MC_SSH_PORT`, `MC_JAVA_PORT`, `MC_BEDROCK_PORT`, `MC_BDS_PORT`, `MC_BDS_UDP_START`, and `MC_BDS_UDP_END` override the ports. The defaults are the sshd port (else 22), `25565`, `19132`, `19133`, `19140`, and `19155`.

`19132/tcp` is required as well as `19132/udp`. Geyser's NetherNet transport uses TCP for signaling and UDP for WebRTC. The Bedrock Dedicated Server sidecar uses NetherNet on `19133/tcp` plus gameplay UDP `19140-19155`. UDP `19133` stays open for leftover RakNet clients. Applying this file on a host that still has the older ruleset arms the same five-minute `fw-revert` timer; confirm from a new SSH session.

## Tests

```bash
tests/bootstrap-host.sh
```

That runs `bash -n`, `shellcheck` when it is installed, `--dry-run`, and checks the rendered firewall against `ops/firewall/nftables.conf`. `tests/ops-host.sh` covers the pass-2 script, idle reboot, `mc-rcon`, and `mc-offsite`. `tests/deploy.sh` covers the Quadlet deploy scripts. None of these tests need root or change the system. CI runs them on the script-portability job and shellchecks every shell script under `ops/` and `deploy/` on the build job.
