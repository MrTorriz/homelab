<!-- facts: containers=49 snapshot=2026-12-26 -->
# Metrics: snapshot 2026-12-26

Numbers, not adjectives. Everything in the first table was read from the live
host on 2026-12-26 with the command in the *Source* column. The second table
lists figures that were **not** re-measured; they are kept as history, not as
current state.

## Measured 2026-12-26

| Metric | Value | Source (command) |
|---|---|---|
| Platform | Bare-metal Ubuntu, no hypervisor | `systemd-detect-virt` → `none` |
| OS | Ubuntu 26.04.1 LTS · kernel 7.0.0-56-generic | `grep PRETTY_NAME /etc/os-release; uname -r` |
| Docker / Compose | 29.1.3 / 2.40.3 | `docker version; docker compose version` |
| Containers | **49 running / 0 unhealthy** | `docker ps; docker ps --filter health=unhealthy` |
| Services defined in this repo | 48 (+1 personal service with a private image, not published) | `docker/compose.yml` |
| Privileged containers | **0 / 49** | `docker inspect --format '{{.HostConfig.Privileged}}' $(docker ps -q)` |
| `no-new-privileges` | **49 / 49** | `docker inspect --format '{{.HostConfig.SecurityOpt}}' $(docker ps -q)` |
| Added capabilities | 3 / 49: `NET_ADMIN` (tunnel egress sidecar), `SYS_RAWIO` (Scrutiny, SMART), `SETGID` (containerd read filter, read-only root filesystem) | `docker inspect --format '{{.HostConfig.CapAdd}}' $(docker ps -q)` |
| Memory caps (`mem_limit`) | 24 / 49, every service that has grown under load | `docker inspect --format '{{.HostConfig.Memory}}' $(docker ps -q)` |
| Published ports on `0.0.0.0` | **0**: every published port binds the LAN address | `docker ps --format '{{.Ports}}'` |
| CPU / RAM | 6 cores · 15.5 GiB, 5.3 GiB in use · 2 GB swap file (`vm.swappiness=10`) | `nproc; free -h; swapon --show` |
| GPU | RTX 2060, driver 580.196.07, shared by Jellyfin, Tdarr and Immich ML | `nvidia-smi` |
| Disk `/` (NVMe) | 65 % | `df -h /` |
| Disk `${STORAGE_DIR}` | 65 % | `df -h` |
| Disk `${MEDIA_DIR}` | **93 %** | `df -h` |
| VPN | Mullvad connected, lockdown mode on; the host exit **and** the qBittorrent exit both report `mullvad_exit_ip: true` | `mullvad status`; `curl https://am.i.mullvad.net/json` on the host and inside the container |
| Host firewall (nftables) | `input`, `output` and `forward` policies all `drop` outside the tunnel | `nft list ruleset` |
| IPv6 | 0 global addresses, 0 IPv6 routes | `ip -6 addr show scope global; ip -6 route` |
| Port forwards on the router | **0**, UPnP off | the gateway's API and UI |
| UFW | active · deny incoming / allow outgoing / deny routed · 19 rules | `ufw status verbose` |
| fail2ban | active · jail `sshd` · 0 banned / 0 failed since boot | `fail2ban-client status sshd` |
| Tunnel | 3 of 4 edge connections up; the fourth has been refused since 2026-12-18 and external access is unaffected | `cloudflared`'s metrics port |
| Backup, restic | last run 2026-12-26 02:45 UTC, zero errors · repository 35 GB | `restic snapshots`; `du` |
| Backup, local archive | 2026-12-26, 12 GB including six database dumps | backup directory listing |
| Event watchers (systemd) | `docker-watcher`, `file-watcher`, `npm-monitor` and `docker-events-ntfy` all active | `systemctl is-active …` |
| Cron | 20 user lines + 5 root lines | `crontab -l; sudo crontab -l` |
| Healthcheck | 76 checks every 15 min, all passing (the published `scripts/healthcheck.sh` covers the same areas) | live `healthcheck.sh` |
| Alerters in this repo | **23**: 22 scripts call the shared `ntfy_send`, and `npm-monitor.py` pushes on its own | `git grep -l ntfy_send -- 'scripts/*.sh' 'scripts/*.py'` minus `lib.sh`, which defines it |
| Logs | 30 days in Loki: the journal and every container's output | `retention_period` in `monitoring/loki/loki.yml` |
| Host uptime | 22 hours, rebooted 2026-12-25 into kernel 7.0.0-56 | `uptime -p` |

## Not re-measured

| Metric | Last value | Last measured | Status |
|---|---|---|---|
| UFW drops, rolling 7 days | 22 701 packets | April 2026 | not re-measured |
| Power draw (idle / load) | ~80 W / ~200 W | 2026-07-03 | nothing collects host power at the moment; see [running cost](hardware.md#running-cost) |

## What these numbers mean

- **0 fail2ban bans** does not mean that nobody tries. Password login is off and SSH only answers admin addresses on the LAN, so there is nothing for fail2ban to react to.
- **49/49 and 0 privileged** describe the whole host, not just what this repo defines. The three containers that need more than the default capability set get exactly one each.
- **93 % on the media disk** is the next thing to deal with. Media is replaceable and the disk is meant to be nearly full, so the alarm sits at 5 % free there and at 10 % free on the system disk.
- **Egress through Mullvad** covers the server. The host resolves DNS through the tunnel, while AdGuard Home serves the other devices on the LAN. See [network](network.md#dns).

## How to reproduce

```bash
systemd-detect-virt
docker ps --format '{{.Names}}' | wc -l
docker ps --filter health=unhealthy -q | wc -l
docker inspect --format '{{.Name}} {{.HostConfig.Privileged}} {{.HostConfig.CapAdd}} {{.HostConfig.Memory}} {{.HostConfig.SecurityOpt}}' $(docker ps -q)
docker ps --format '{{.Ports}}' | tr ',' '\n' | grep -c '0.0.0.0' || true
sudo ufw status verbose
sudo nft list ruleset | grep -A1 -E 'chain (input|output|forward)'
sudo fail2ban-client status sshd
mullvad status; curl -s https://am.i.mullvad.net/json
docker exec qbittorrent wget -qO- https://am.i.mullvad.net/json
ip -6 addr show scope global; ip -6 route
df -h / "$STORAGE_DIR" "$MEDIA_DIR"
systemctl is-active docker-watcher file-watcher npm-monitor docker-events-ntfy
```
