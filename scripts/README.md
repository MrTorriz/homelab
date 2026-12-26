# Scripts

The scripts that keep the homelab honest: mostly bash, some Python. The shell scripts source `lib.sh` for shared helpers (notifications, locking, log rotation).

| Script | Purpose | Schedule |
|---|---|---|
| `healthcheck.sh` | Containers, VPN exits, systemd units, hostnames, disk space, backup age | every 15 min |
| `vpn-killswitch-check.sh` | Prove the host and the torrent client both exit via Mullvad, lockdown is on and no IPv6 route exists | every 30 min |
| `vpn-watchdog.sh` | Reconnect a tunnel that passes no traffic; repair the Cloudflare path without leaving the VPN | every 15 min |
| `lib.sh` | Shared functions (`ntfy_send`, `ntfy_url`, `log_rotate`, `single_instance`) | sourced |

## What a healthcheck says

Nothing, as long as everything works: one line in the log and no push. When something breaks there is one push for the whole set of problems, not one for each run:

```text
2026-12-26T08:33:26+01:00 FAIL: container down: nextcloud; VPN: the host does not exit through Mullvad
    → push   "Homelab: 2 problem(s)"
2026-12-26T08:48:26+01:00 FAIL: container down: nextcloud; VPN: the host does not exit through Mullvad
    → no push, already reported
2026-12-26T09:03:26+01:00 OK
    → push   "Homelab: all clear"
```

## Subdirectories

Heavier automation lives one level deeper, grouped by intent:

| Directory | What's in it |
|---|---|
| `backup/` | Encrypted restic snapshots with a monthly restore test, a plain archive with consistent database dumps, weekly verification of both |
| `security/` | Aggregated read-only audit (`security-check.sh` + lib), weekly digest, cert expiry, virus scan, UFW summary |
| `monitoring/` | Temperature watch, restart-loop alerter, Docker event watcher, proxy log watcher, image freshness, Homepage stats generator |
| `maintenance/` | Container updates with rollback, guarded weekly reboot, Docker cleanup, log hygiene, weekly reports |
| `motd/` | SSH login banner (`00-custom-header`) and its data collector (`homelab-motd-data`, run by a systemd timer) |

Each subdirectory holds standalone scripts; the shell ones source `../lib.sh`. Read the header comment at the top of any script for required env vars.

`motd/00-custom-header` is what every SSH login lands on: system, storage with SMART temperatures, the leak checks (Mullvad lockdown, qBittorrent bound to the tunnel, no IPv6 route, Cloudflare tunnel, AdGuard) and services, each with a status dot. It reads fast values live and slow ones from `/run/homelab-motd/data.json`, which `homelab-motd-data` refreshes every five minutes from [`homelab-motd-data.timer`](systemd/homelab-motd-data.timer), so a login never waits and makes no web calls. Paths, disks and the login user are set with the `MOTD_*`, `APPDATA`, `STORAGE_DIR` and `MEDIA_DIR` variables named at the top of each file; `MOTD_DEMO=1` swaps addresses and the VPN relay for labels.

<p align="center">
  <img src="../docs/img/server-motd.gif" alt="SSH login banner with an orange Ubuntu logo and System, Storage, Network &amp; privacy and Services sections, each row with a status dot" width="900"/>
  <br/>
  <sub>Fixed snapshot from 2026-12-26 in demo mode (<code>scripts/demo/server-motd-demo.sh</code>): the live values, with addresses and the VPN relay replaced by labels.</sub>
</p>

The full schedule that ties these together lives in [`crontab.example`](crontab.example).

## Conventions

- Strict mode everywhere: `set -euo pipefail`, or `-uo` where a failed check must not stop the ones after it
- Every script accepts environment overrides for paths (e.g. `LIVE_DOCKER`, `NTFY_TOPIC`, `LOG_DIR`, `BACKUP_DIR`)
- Push notifications go through ntfy; the token is passed to `curl` on stdin, never as an argument
- Jobs that can overlap take a lock, and jobs that change something have a `--check` mode or log what they would do
- Logs land in `~/logs/` and self-rotate via `log_rotate`

## Suggested cron

A complete example with comments lives in [`crontab.example`](crontab.example). The minimum to get useful coverage:

```cron
*/15 *  * * *   $HOME/scripts/healthcheck.sh
*/30 *  * * *   $HOME/scripts/vpn-killswitch-check.sh
7,22,37,52 * * * *  $HOME/scripts/vpn-watchdog.sh
```

## Why bash, and when not

Most of these glue other commands together, and bash is good at that: nothing to install, and readable in a terminal six months later. The ones that parse structured data (`npm-monitor.py`, `image-freshness.py`, `verify-backup-archive.py`) are Python. Several of the [alarms that could not ring](../docs/lessons-learned.md#the-healthcheck-that-could-not-see-a-missing-container) were a shell one-liner that should have been a comparison.
