<div align="center">

# Homelab

**49 Docker containers on one bare-metal Ubuntu server. All traffic leaves through a VPN, nothing is port-forwarded, and every claim below was measured on the running system.**

[![CI](https://img.shields.io/github/actions/workflow/status/MrTorriz/homelab/lint.yml?branch=main&style=flat-square&logo=githubactions&logoColor=white&label=CI)](https://github.com/MrTorriz/homelab/actions/workflows/lint.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg?style=flat-square)](LICENSE)
[![Containers](https://img.shields.io/badge/containers-49-blue?style=flat-square&logo=docker&logoColor=white)](docker/README.md)
[![Ubuntu](https://img.shields.io/badge/Ubuntu-26.04_LTS-E95420?style=flat-square&logo=ubuntu&logoColor=white)](docs/hardware.md)
[![Ingress](https://img.shields.io/badge/ingress-cloudflare_tunnel-brightgreen?style=flat-square&logo=cloudflare&logoColor=white)](docs/security.md)
[![Egress](https://img.shields.io/badge/egress-mullvad_lockdown-294D73?style=flat-square&logo=mullvad&logoColor=white)](security/vpn-killswitch.md)

<img src="docs/img/homepage-public.png" alt="Homepage dashboard on a dark circuit-board background: logo, date, clock and weather, a CPU, memory and disk panel, then Network, System and Media groups, media management and twelve shortcuts" width="900"/>

</div>

## At a glance

- **Nothing leaves outside the VPN.** The whole host egresses through Mullvad in lockdown mode and IPv6 is off. A scheduled check asks an outside service which exit the host *and* the torrent client actually use.
- **No open ports.** The router forwards nothing and UPnP is off. External access rides an outbound Cloudflare Tunnel behind Cloudflare Access.
- **Contained containers.** `no-new-privileges` on all 49, none privileged, no port on `0.0.0.0`, and nothing but filtering proxies touches the Docker and containerd sockets.
- **Monitoring that reports its own blind spots.** Metrics in Prometheus, logs in Loki, 23 alerters that push to the phone, a 76-point healthcheck every 15 minutes, and a tunnel alert that still arrives when the host is dead.
- **Updates with a way back.** 28 low-risk containers update themselves twice a week, are checked, and roll back on failure. Everything stateful is updated by hand.
- **Backups that have been restored.** Encrypted restic snapshots every night, on a different physical disk, with a restore test every month.

### Verified snapshot: 2026-12-26

| | |
|---|---|
| Platform | Bare-metal Ubuntu 26.04.1 · kernel 7.0.0-56 · no hypervisor |
| Containers | 49 running · 0 unhealthy · 0 privileged · 49/49 `no-new-privileges` |
| Docker / Compose | 29.1.3 / 2.40.3 |
| Hardware | i5-9400F · 16 GB · RTX 2060 (NVENC + Immich ML) · NVMe + 2 × 4 TB HDD |
| Network | UniFi gateway and managed switch · isolated guest VLAN · 0 port forwards |
| Storage | `/` 65 % · storage 65 % · media 93 % |
| Egress | Mullvad WireGuard in lockdown mode; host and torrent exits both verified |
| Ingress | Cloudflare Tunnel + Access |

<sub>Read from the live system on the date above; nothing here updates automatically. How each number was measured, and what was not: <a href="docs/metrics.md">docs/metrics.md</a>.</sub>

> **What this is.** A sanitized public reference of a real, running homelab. The live configuration is the source of truth and lives in a private repository; this repo mirrors it with hostnames, domains and identifiers replaced. It is not drop-in reproducible: paths, secrets and hardware assumptions belong to one specific box.
>
> **Sanitization policy.** Real internal addresses are never published. Examples use documentation-only values, variables or descriptive labels, and the network topology is generalized. The host's name *mserver* (the dashboard logo and the login banner's `user@host` line) is the only deliberate exception. Location, domains, account names, MAC addresses, disk serials, VPN relay names, e-mail addresses and the ISP's name are replaced or removed.

## Architecture

<p align="center">
  <a href="docs/img/architecture.svg">
    <img src="docs/img/architecture.svg" alt="Homelab architecture: network edge, bare-metal Docker host, applications, observability, storage and VPN egress" width="900"/>
  </a><br/>
  <sub>Trust boundaries, storage paths and observability. Click to open at full size.</sub>
</p>

One host, on purpose: one OS to patch, one firewall to audit, one set of backups to verify. The stack spent the summer of 2026 in a VM on a Proxmox host ([proxmox-homelab](https://github.com/MrTorriz/proxmox-homelab)) and was moved back to bare metal with a verified block-level copy. [Why the hypervisor went](docs/decisions.md#platform-bare-metal-after-a-hypervisor-detour).

## What went wrong, and what it taught

The most useful pages in this repo are the failures:

- [**A firewall rule that matched nothing for ten weeks**](docs/lessons-learned.md#a-firewall-rule-that-matched-nothing-for-ten-weeks): why packet counters beat config review.
- [**A read-only socket is not read-only**](docs/lessons-learned.md#a-read-only-socket-is-not-read-only): how a metrics exporter could have taken over the host.
- [**The healthcheck that could not see a missing container**](docs/lessons-learned.md#the-healthcheck-that-could-not-see-a-missing-container): four alarms that were not able to ring.
- [**The tunnel that could not reach its edge**](docs/lessons-learned.md#the-tunnel-that-could-not-reach-its-edge): keeping Cloudflare Tunnel inside the VPN when the direct path broke.
- [**A fail-closed guard that closed too late**](docs/lessons-learned.md#a-fail-closed-guard-that-closed-too-late): when *Connected* is a claim, not a test.

## What runs here

| Area | Services |
|---|---|
| **Access and network** | Nginx Proxy Manager, cloudflared with its WARP egress sidecar, AdGuard Home, Speedtest Tracker |
| **Dashboards** | Homepage, Glance in two themes, Miniflux |
| **Observability** | Prometheus, Grafana, Loki, Alloy, exporters, cAdvisor, Glances, Scrutiny, Uptime Kuma |
| **Media** | Jellyfin with NVENC, the *arr stack, qBittorrent bound to the VPN, Tdarr, Seerr, Audiobookshelf |
| **Photos and files** | Immich and Nextcloud with their databases and caches |
| **Operations** | Portainer, Dozzle, Watchtower (monitor-only), diun, ntfy, Docker and containerd proxies |

[`docker/compose.yml`](docker/compose.yml) defines 48 services, listed in the [service catalogue](docker/README.md#service-catalogue). The 49th container on the live host is a personal service with a private image and is not published.

## Showcase

<p align="center">
  <img src="docs/img/grafana-overview.png" alt="Grafana Homelab Overview: host stats, CPU and memory over 24 hours, top containers, GPU load with NVENC sessions, temperatures, disks and network" width="900"/><br/>
  <sub><b>Grafana.</b> Host, containers, GPU, disks and network on one screen, with the VPN tunnel beside the physical link. JSON: <a href="monitoring/grafana/dashboards/homelab-overview.json">homelab-overview.json</a>.</sub>
</p>

<p align="center">
  <img src="docs/img/server-motd.gif" alt="SSH login banner: Ubuntu logo in orange beside System, Storage, Network and privacy, and Services sections, each row with a status dot" width="900"/><br/>
  <sub><b>Login banner.</b> What an SSH login shows. Rows that only matter when they fail stay hidden until they do. Source: <a href="scripts/motd/00-custom-header">00-custom-header</a>.</sub>
</p>

<details>
<summary><b>More terminal demos: alerting and the VPN kill switch</b></summary>

<br/>

<p align="center">
  <img src="docs/img/alerting.gif" alt="Detection layer: the watchers, what is only logged, and the events that reach the phone" width="900"/><br/>
  <sub><b>Detection layer.</b> What is watched, what is only logged and what reaches the phone. Synthetic values.</sub>
</p>

<p align="center">
  <img src="docs/img/vpn-killswitch.gif" alt="vpn-killswitch-check with the tunnel up, then after mullvad disconnect nothing gets out, then mullvad connect" width="900"/><br/>
  <sub><b>Kill-switch check.</b> Host and torrent client exit via Mullvad, and nothing gets out when the tunnel drops. Synthetic values.</sub>
</p>

</details>

## Repo layout

| Directory | Contents |
|---|---|
| [`docker/`](docker/) | Compose stack, `.env.example`, WARP egress sidecar, containerd read filter |
| [`monitoring/`](monitoring/) | Prometheus, Loki and Alloy config, Grafana provisioning and the overview dashboard |
| [`scripts/`](scripts/) | Healthcheck, VPN checks, `backup/`, `security/`, `monitoring/`, `maintenance/`, `motd/`, `systemd/` |
| [`security/`](security/) | UFW baseline, fail2ban, SSH, sysctl, VPN kill switch, hardening checklist |
| [`homepage/`](homepage/) | Homepage config and styles, and the two Glance instances |
| [`docs/`](docs/) | Architecture, network, security, observability, metrics, runbook, recovery, decisions, lessons |
| [`.github/workflows/`](.github/workflows/) | CI: ShellCheck, yamllint, markdownlint, gitleaks, Compose validation, link and fact checks |

## Documentation

| Read this | For |
|---|---|
| [Architecture](docs/architecture.md) | How traffic, storage and trust flow through the host |
| [Network](docs/network.md) | Gateway, guest VLAN, DNS enforcement, what is closed and how to check it |
| [Security](docs/security.md) | Threat model, STRIDE table and the controls, layer by layer |
| [Observability](docs/observability.md) | Metrics, logs, events and health, and what is allowed to wake you up |
| [Metrics](docs/metrics.md) | What was measured on 2026-12-26, with the command for each number |
| [Runbook](docs/runbook.md) | Incident playbooks for 03:00 |
| [Disaster recovery](docs/disaster-recovery.md) | Backup design, restore tests, and the risk that is accepted |
| [Decisions](docs/decisions.md) | Why these tools and not the alternatives |
| [Lessons learned](docs/lessons-learned.md) | What went wrong, why, and what changed |
| [Hardware](docs/hardware.md) | Specs, storage layout, running cost |

## Reusing pieces

Nothing here is meant to be run as-is, but the parts are separable:

```bash
git clone https://github.com/MrTorriz/homelab.git && cd homelab

# Compose stack: needs a filled-in .env and the paths and GPU it assumes
cp docker/.env.example docker/.env && $EDITOR docker/.env
(cd docker && docker compose config -q)      # validate before you run anything

# Firewall baseline (idempotent; review LAN_CIDR and ADMIN_IPS first)
sudo bash security/ufw-baseline.sh

# Schedules and units for the alerters
less scripts/crontab.example scripts/systemd/README.md
```

Set `LAN_IFACE` to the name of your own NIC (`ip -br link`). A firewall rule that names an interface is only as good as that name; [this one](docs/lessons-learned.md#a-firewall-rule-that-matched-nothing-for-ten-weeks) matched nothing for ten weeks.

Found something that should have been redacted, or a weakness someone could copy? See [SECURITY.md](SECURITY.md).

## License

[MIT](LICENSE). Fork it, copy bits, learn from it.
