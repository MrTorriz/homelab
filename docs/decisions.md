# Design decisions

The "why this and not the obvious alternative" file.

## Platform: bare metal, after a hypervisor detour

In June 2026 the box was rebuilt as a Proxmox VE host, with this stack in one VM and the GPU and both HDDs passed through to it ([proxmox-homelab](https://github.com/MrTorriz/proxmox-homelab) documents that layer). In September 2026 the hypervisor was removed again; the same Ubuntu installation now runs directly on the hardware.

What three months of virtualization showed:

- **The hypervisor ended up hosting one production VM.** Two of the lab VMs were never installed, the other two were not kept, and the WireGuard gateway VM carried little more than keepalives.
- **The layer was not free.** The workload VM was capped at 10 GB of the box's 16 GB, passthrough had to be maintained for the GPU and both disks, and there was a second OS with its own firewall to patch and audit. One migration side effect — a firewall rule still bound to the old NIC name — went unnoticed for ten weeks ([lessons learned](lessons-learned.md#a-firewall-rule-that-matched-nothing-for-ten-weeks)).
- **Snapshots were the one real loss.** They are replaced by nightly restic snapshots, a weekly one of the system disk, and a database copy and rollback tag before every stateful upgrade.

How it was moved back: no reinstall and no service-by-service rebuild. The VM's system disk was exported cold, verified by SHA-256 against an independent copy, booted in an isolated lab for service tests, and then written to the physical SSD with both data HDDs held kernel read-only for the entire switch. The result is the same installation, history and all, with `systemd-detect-virt` reporting `none` and the full 16 GB available. Network labs now run as GNS3 projects on the host, which covers the lab use case without a hypervisor.

## DNS: AdGuard Home over Pi-hole

Both block ads and serve LAN DNS. AdGuard Home wins on:

- Native DoH/DoT upstream support without extra packaging
- Per-client rules and rewrites in a clean UI
- Single Go binary, ships in an official Docker image

Pi-hole is fine, but the architecture (lighttpd + dnsmasq + PHP) is more moving parts than the job needs.

## VPN: Mullvad, host-wide, in lockdown mode

- Anonymous account number, no email required
- Audited, jurisdiction outside Five Eyes
- WireGuard with a lockdown mode that is enforced in the kernel firewall, not by a userspace agent that "tries hard"

The VPN covers the whole host, not one container. Every outbound packet either enters the tunnel or is dropped, so a crashed, restarted or misconfigured service can never fall back to the ISP route. qBittorrent is additionally pinned to the WireGuard interface, and both exits are checked by the healthcheck.

## External access: Cloudflare Tunnel over port forwarding

Port forwarding requires:

- A static or dynamic-DNS-tracked public IP
- An open port on the router
- A daemon to validate certificates and terminate TLS

Cloudflare Tunnel needs:

- An outbound connection from a daemon
- An identity provider for the login

The home IP never appears in public DNS, and the tunnel needs no forwarded port. If the tunnel daemon fails, the worst case is "external access stops" — not "compromised endpoint exposed".

The tunnel is opened from inside the VPN. When the direct path from the VPN exit to Cloudflare's tunnel port stopped working in October 2026, the fix was not to let `cloudflared` bypass Mullvad but to give it a WARP client sidecar whose own encrypted transport runs through the Mullvad tunnel ([`docker/cloudflare-egress/`](../docker/cloudflare-egress/README.md)).

Trade-off: Cloudflare sees TLS-terminated traffic. Acceptable for personal services; not acceptable for anything genuinely sensitive.

## Reverse proxy: NPM over Caddy/Traefik

NPM gives a UI for cert management and proxy hosts. For a small, hand-tuned stack with about 30 hostnames, the UI is faster than editing config files. Caddy/Traefik would be the right answer at 100+ hosts or for full GitOps.

## Containers: Docker Compose over Kubernetes

Single host, no rolling deploys needed, no autoscaling. Compose is the right tool. Kubernetes solves problems this stack doesn't have.

## Updates: automatic where a rollback is cheap

This has been changed twice, and both earlier versions were wrong in their own way.

1. **Everything, every night.** Watchtower replaced any image without an opt-out label. A broken release could land unattended on a database.
2. **Nothing, ever.** Watchtower only reported, and updates were applied by hand. That was safe until the list grew long enough to be ignored.
3. **Now: split by what a failure costs.**

| Group | How | Why |
|---|---|---|
| 28 low-risk containers | Twice a week from the host: pull, tag the old image, recreate, check, roll back on failure | No state that a new version can damage |
| Databases, Immich, Nextcloud, reverse proxy, DNS, torrent client, socket proxies | By hand, after the release notes, with a database copy and a rollback tag | A migration cannot be rolled back with an image |
| cloudflared | Monthly, with a public probe before and after | It is the way in |
| Ubuntu security updates | Unattended, except the GPU driver | [The driver needs a reboot](lessons-learned.md#a-driver-that-was-updated-but-not-loaded) |

The job runs from the host's cron, so no container needs write access to Docker. Watchtower and diun still report. [`image-freshness.py`](../scripts/monitoring/image-freshness.py) covers what they cannot see: images that [stopped being published](lessons-learned.md#the-image-that-stopped-moving).

The weak point is the check. It is only as good as the service's own healthcheck, which [one update proved](lessons-learned.md#an-update-that-passed-every-check-and-served-nothing).

## Memory caps: limits, not reservations

After an Immich ML + ffmpeg burst starved the box and took the tunnel down with it ([lessons learned](lessons-learned.md#one-service-starved-the-rest)), every service that can balloon got a hard `mem_limit`: 24 of 49 containers today. They are ceilings, not reservations: nothing is allocated up front, and a 2 GB swap file with `vm.swappiness=10` absorbs short peaks. A container that hits its cap is OOM-killed and restarted on its own instead of dragging the host into swap.

## Monitoring: independent layers, plus one outside the box

The first version was a script that asked "is anything broken?" every 15 minutes. It said nothing about trends, nothing about what had just happened, and nothing about why. Each of those became its own layer: metrics, events and logs. They are kept apart on purpose, so that one can break without blinding the others ([observability](observability.md)).

What they still share is the host. That is why Cloudflare's tunnel e-mail is part of the design: it arrives when the box is dead.

## Logs: Loki and Alloy

Until December 2026 the logs were in the journal and in `docker logs`. That works while the container still exists and you know which one to ask. After a recreate, the evidence was gone.

- **Loki over Elasticsearch or Graylog.** It indexes labels, not the text, and runs in about 150 MB of memory. A full-text index for one host would cost more than everything it watches.
- **Alloy over Promtail.** Promtail is no longer developed.
- **Grafana was already there.** No new interface, no new login.
- **30 days.** Long enough to find the start of a problem, short enough to forget about the disk.

Loki has no login, so it is on an internal network that only Alloy and Grafana can reach.

## Backups: restic, and no cloud

Two changes in November 2026:

- **restic replaced the nightly cloud sync.** Snapshots give history, where the old copy gave last night. Deduplication keeps 17 versions and the system disk in 35 GB.
- **The copy outside the house was dropped.** The cloud subscription ended, and paying for a new one was considered and declined. This is a real step down in protection, and the [recovery plan](disaster-recovery.md#the-accepted-risk) says so in plain words.

The local `tar.gz` archive stays next to it. It needs no password and no special tool, which is worth 12 GB.

Borg would have done the same job. restic is one static binary, and its restore can read a single file straight from a snapshot, which is what the monthly test uses.

## Network: a gateway that can say no

The ISP's router could not block outbound DNS, show what a device was doing, or put guests on their own network. A UniFi gateway and a managed switch replaced it and the old unmanaged switch in December 2026.

- **A guest network with its own VLAN** instead of sharing the password to everything.
- **DNS that is enforced** instead of suggested ([network](network.md#dns)).
- **Intrusion prevention**, which filled part of the gap described below.
- **A separate network for smart-home devices was built and removed again.** There were no devices to put on it.

OPNsense on a small PC would have given more control, for one more machine to patch. The gateway has no job other than being one.

## Network IDS: tried, and retired

CrowdSec ran here first. For a single host most of its value — the community blocklist and bouncers across many machines — was out of reach, and `fail2ban` already produced the same bans from the same SSH and proxy logs with far fewer moving parts. It was replaced by Suricata in passive mode on the LAN interface, for the visibility CrowdSec did not give: lateral traffic, suspicious DNS, exploit signatures.

Suricata did not come back after the move into the VM in June 2026, nor after the return to bare metal, and its reference config was removed in October 2026 rather than left to look deployed. What covers the ground today: intrusion prevention in the gateway since December 2026, `fail2ban` for brute force, alerts for unexpected logins and changed key files, and proxy scan detection. The gateway sees traffic that crosses it, not traffic between two devices on the same network, so lateral movement is still a known gap.

## What got removed and why

| Component | Reason removed |
|---|---|
| Proxmox VE | One production VM did not justify a hypervisor — see [Platform](#platform-bare-metal-after-a-hypervisor-detour). |
| Scaphandre | Host power metrics needed a root-capable container; dropped during the VM period and not brought back. |
| Authentik | Cloudflare Access + per-app auth is sufficient for a single user. Authentik was a service to maintain for a problem I didn't have. |
| Paperless-ngx | OCR pipeline was used twice in six months. Not worth the running cost. |
| CrowdSec | `fail2ban` covers brute force with fewer moving parts — see [Network IDS](#network-ids-tried-and-retired). |
| Suricata | Not redeployed after June 2026; the gateway does this now. |
| Off-site cloud backup | Ended with the subscription in November 2026 — see [Backups](#backups-restic-and-no-cloud). |
| The ISP's router and an unmanaged switch | Replaced in December 2026 — see [Network](#network-a-gateway-that-can-say-no). |

## Nextcloud, second time around

Nextcloud was removed earlier in the project's life ("photos moved to Immich, documents to a simpler setup"). It's back. The pull factor was that the simpler setup never gave full WebDAV plus calendar plus contacts plus cross-device sync from a single source, and stitching those together piecemeal was more friction than running Nextcloud properly.

It sits behind NPM at `nextcloud.${DOMAIN}` with its own Postgres 16 and Redis 7 on the Nextcloud network. Bulk storage lives on the HDD as External Storage under `${STORAGE_DIR}/Nextcloud/` so the SSD stays for hot config only. 2FA is enabled, the admin account is unique to this service, and trusted-domain handling is locked to the proxied hostname.

**The trade-off, named:** Nextcloud brings real operational complexity — a Postgres to back up, a Redis to keep healthy, an upgrade path that requires care, and a permission model that's easy to misconfigure. It earns that complexity through the *combined* feature set (files + calendar + contacts + WebDAV) rather than any single piece. Immich still owns photos because it's better at it; Nextcloud owns the rest.

## Future directions

- UPS — identified gap
- More RAM, before the next Postgres-backed service
- A backup disk that is rotated out of the house
- A probe on another machine, so an outage is reported while it lasts
- The gateway's logs in Loki
- Splitting the host: keep media/photos here, move security/observability to a separate small box, so a host outage doesn't blind the alerting
