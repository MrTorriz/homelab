# Docker Stack

A self-hosted stack covering media, photos, files & sync, DNS, security,
observability and reverse proxy. `compose.yml` defines **48 services**; the
live host runs **49 containers** (2026-12-26). The extra one is a personal
service built from a private image and is not documented here.

## Quick start

```bash
cp .env.example .env
$EDITOR .env
docker compose config -q
docker compose build cloudflare-egress
docker compose up -d
```

## Service catalogue

| Category | Service | Port (LAN) | Purpose |
|---|---|---|---|
| **Reverse proxy** | Nginx Proxy Manager | 80/81/443 | TLS termination + LE certs |
| **Tunnel ingress** | cloudflared | – (no network of its own) | Outbound Cloudflare Tunnel for external access |
| | cloudflare-egress | – | WARP client whose namespace cloudflared shares; its transport rides inside the host VPN ([details](cloudflare-egress/README.md)) |
| **Dashboards** | Homepage | – (via NPM only) | Service overview |
| | Glance (default) | 8092 | Personal start page |
| | Glance (amber) | 8095 | Same start page, alternative theme |
| **Docker** | Docker Socket Proxy (ro) | – (`socket-ro`) | Read-only Docker API |
| | Docker Socket Proxy (rw) | – (`socket-rw`, internal) | Write API, Portainer only |
| | containerd-proxy | – (no network) | One containerd call for cAdvisor, nothing else |
| | Portainer | 9000 | Container management |
| | Dozzle | 8888 | Live container logs |
| | Watchtower | – | Nightly monitor-only update check, 02:00 UTC (nicholas-fedor fork) |
| | diun | – | Weekly image-update radar, Sunday 07:00 UTC (report only) |
| **Media** | Jellyfin | 8096 (+7359/udp discovery) | Streaming server (NVENC) |
| | Sonarr | 8989 | TV automation |
| | Radarr | 7878 | Movie automation |
| | Lidarr | 8686 | Music automation |
| | Bazarr | 6767 | Subtitle automation |
| | Prowlarr | 9696 | Indexer aggregator |
| | qBittorrent | 8080 (VPN-bound) | Torrent client |
| | FlareSolverr | 8191 | Cloudflare bypass for indexers |
| | Tdarr | 8265/8266 | Transcode pipeline (NVENC) |
| | Seerr | 5055 | Request UI |
| | Audiobookshelf | 8000 | Audiobooks + podcasts |
| **Photos** | Immich (server) | 2283 | Photo backup |
| | Immich (ML) | – | Face/object recognition (GPU) |
| | Immich Postgres | – | Postgres 14 with VectorChord + pgvecto.rs |
| | Immich Valkey | – | Job queue (valkey:9) |
| **Files & sync** | Nextcloud | 8081 | Files, calendar, contacts |
| | Nextcloud Postgres | – | DB (postgres:16-alpine) |
| | Nextcloud Redis | – | Cache + file lock (redis:7-alpine) |
| **DNS** | AdGuard Home | host net :53 | LAN-wide DNS + ad-blocking |
| **Observability** | Uptime Kuma | – (via NPM only) | HTTP checks for the web services |
| | Glances | host net :61208 | System metrics |
| | Scrutiny | 8082 | SMART monitoring |
| | Speedtest Tracker | host net :8765 | Connection baseline, measured through the VPN |
| **Notifications** | ntfy | 8084 | Webhook → push |
| | Miniflux | 8070 | RSS reader |
| | Miniflux Postgres | – | DB |
| **Utilities** | IT-Tools | 8090 | Dev/ops one-liners |
| | draw.io | 8108 | Diagram editor |
| **Metrics and logs** | Prometheus | 9090 | Metrics, 90 days |
| | Loki | – (`logs`, internal) | Logs, 30 days |
| | Alloy | – | Ships the journal and container output to Loki |
| | Grafana | 3001 | Dashboards and log search |
| | node-exporter | – | Host metrics |
| | nvidia-gpu-exporter | – | GPU watts/temp/utilisation |
| | cadvisor | – | Per-container metrics |

48 rows above; the 49th container on the live host is a personal service with a
private image, deliberately left out of this repo.

## Conventions

- **Hardening:** every container runs `security_opt: [no-new-privileges:true]` and none is `privileged`. Three get one added capability each: `SYS_RAWIO` for Scrutiny, `NET_ADMIN` (and `/dev/net/tun`) for cloudflare-egress and `SETGID` for containerd-proxy
- **Bind interfaces:** ports bind to `${LAN_IP}` only — never `0.0.0.0`
- **Memory ceilings:** 23 services carry a `mem_limit` — everything that can grow under load (Immich, Tdarr, Jellyfin, Nextcloud, the *arr apps, Prometheus, cAdvisor and others). They are ceilings, not reservations; a 2 GB swap file with `vm.swappiness=10` absorbs short peaks
- **Docker socket:** nothing mounts the raw socket except the two proxies. `docker-proxy` (read-only) serves Homepage, Dozzle, diun, Watchtower, cAdvisor and Alloy on `socket-ro`; `docker-proxy-rw` (write) sits on the `internal` network `socket-rw` with Portainer alone. A read-only proxy still answers `docker inspect`, environment variables included, so keep the list of members short
- **Updates:** a host script updates 28 low-risk services on Sundays and Wednesdays at 03:00 UTC, one at a time, and rolls back when the check fails. Databases, the reverse proxy, DNS, the torrent client, Immich, Nextcloud and the socket proxies are updated by hand. Watchtower (monitor-only) and diun report what is available, and 13 services that need extra care also carry `com.centurylinklabs.watchtower.enable=false`. cloudflared has its own monthly job with a public probe before and after. The reasoning is in [decisions](../docs/decisions.md#updates-automatic-where-a-rollback-is-cheap)
- **Storage layout:** `${APPDATA_DIR}` for config, `${MEDIA_DIR}` for media, `${STORAGE_DIR}` for everything else
- **VPN-bound traffic:** the whole host egresses through Mullvad with lockdown on; the torrent client runs in `network_mode: host` and is additionally killswitch-bound to the VPN interface (see `../security/vpn-killswitch.md`)
- **GPU:** Jellyfin (NVENC), Tdarr (NVENC) and Immich (server NVENC + ML CUDA) share the host's RTX 2060 through the NVIDIA container runtime. Immich uses the `${IMMICH_VERSION}-cuda` ML image for CLIP smart-search and `buffalo_l` face detection

## Immich post-install tuning

After first boot, the Immich admin API is used to set non-defaults that aren't expressible in compose:

- **Storage template:** `{{y}}/{{MM}}/{{filename}}` (year/month/filename) so files on disk match albums on dashboard
- **ML concurrency:** smart-search + face detection raised from 2 to 4 (the GPU has headroom)
- **Thumbnail / metadata jobs:** raised from 5 to 6 parallel workers
- **Database backup retention:** 14 → 30 days

These settings live in the Immich Postgres DB; export with `immich-cli` or set via the admin web UI / API.

## Observability stack

Eight containers: Prometheus with three exporters for metrics, Alloy and Loki for logs, Grafana on top, and the containerd filter that lets cAdvisor work without the raw socket. Copy the configuration into place before the first start; the steps are in [`../monitoring/`](../monitoring/README.md), and the design is in [observability](../docs/observability.md).

- **GPU:** without an NVIDIA card, drop `nvidia-gpu-exporter` and its scrape job. The panels show no data instead of breaking.
- **Journal:** Alloy reads `/var/log/journal` through the host's `systemd-journal` group. Set `JOURNAL_GID` from `getent group systemd-journal`.
- **Reload Prometheus** without a restart: `curl -X POST http://${LAN_IP}:9090/-/reload`.

## Related

- [`cloudflare-egress/`](cloudflare-egress/README.md) — tunnel transport inside the VPN
- `../security/` — UFW, fail2ban, SSH, hardening checklist
- `../scripts/` — healthcheck, updates with rollback, backups, ntfy alerters
- `../homepage/` — dashboard config that lights this stack up visually
