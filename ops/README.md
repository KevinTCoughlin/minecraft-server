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
| sysctl | `/etc/sysctl.d/90-hardening.conf` (redirects off, syncookies, ptrace scope, BPF JIT hardening). |
| nftables | `/etc/nftables.conf`. Inbound policy is drop. Allowed: SSH, Minecraft Java `25565/tcp`, Bedrock/Geyser `19132/udp` and `19132/tcp`. The file replaces only `table inet filter` and does not flush the ruleset, so fail2ban's table is left in place. |

On a fresh image, upgrade the base system once before the first run (`apt-get update && apt-get full-upgrade`). The bootstrap does not full-upgrade on later runs.

Set the hostname and timezone yourself. mc-dev uses hostname `mc-dev` and `America/Los_Angeles`. The script leaves both alone so a re-run cannot rename a different host.

## What it does not change

- SSH login methods. `PermitRootLogin` and `PasswordAuthentication` stay in the drop-in that already owns them (on mc-dev, `99-ctrl.conf`). This script refuses to install a hardening file that sets those directives.
- Podman, the `mc` user, linger, and Quadlet units.
- RCON passwords. The password lives only in the host env file (`~mc/.config/minecraft-dev/rcon.env`, mode `0600`). Do not commit that file.
- The provider console is the way back in if a firewall change still blocks SSH after the revert timer fires.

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

`MC_FW_REVERT_AFTER` changes the window (`30s`, `5min`, `1h`). Shorter than 30 seconds is rejected. `MC_SSH_PORT`, `MC_JAVA_PORT`, and `MC_BEDROCK_PORT` override the ports. The defaults are the sshd port (else 22), `25565`, and `19132`.

`19132/tcp` is required as well as `19132/udp`. Geyser's NetherNet transport uses TCP for signaling and UDP for WebRTC. The live ruleset already allows both. Its comment names only the UDP port; the script keeps that text so a host that already has the file does not get a needless reload.

## Tests

```bash
tests/bootstrap-host.sh
```

That runs `bash -n`, `shellcheck` when it is installed, `--dry-run`, and checks the rendered firewall against `ops/firewall/nftables.conf`. It does not need root and does not change the system. CI runs it on the script-portability job and shellchecks `ops/bootstrap-host.sh` on the build job.
