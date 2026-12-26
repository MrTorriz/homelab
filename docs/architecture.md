# Architecture

One bare-metal host with a closed perimeter, VPN-only egress and a small, consistent set of internal rules. Ubuntu runs directly on the hardware and Docker Compose runs the workload.

## Topology

```mermaid
flowchart TB
    Internet([Internet])
    GW["UniFi gateway<br/>firewall · IPS · Wi-Fi · 0 port forwards"]
    SW[Managed switch]
    Guest["Guest Wi-Fi<br/>own VLAN, isolated"]
    Clients[Phones · TV · computers]
    subgraph Host["Docker host (bare metal)"]
        AGH[AdGuard Home]
        Apps[Containers]
        Egress[WARP egress sidecar]
        CFD[cloudflared]
    end

    Internet --- GW --- SW --- Host
    GW --- Clients
    GW --- Guest
    Clients -->|DNS| AGH

    Host ==>|WireGuard, lockdown mode| Mullvad[(Mullvad exit)]
    Mullvad --> Internet
    CFD -.-|shares netns| Egress
    Egress -.->|MASQUE inside the Mullvad tunnel| CF[Cloudflare edge]
```

- **Every packet from the server leaves through Mullvad.** The daemon runs in lockdown mode with LAN sharing on, and the nftables policies for `input`, `output` and `forward` are `drop` for anything that is neither LAN nor tunnel traffic. If the tunnel drops, the host goes quiet instead of falling back to the ISP.
- **Ingress is an outbound tunnel.** `cloudflared` shares the network namespace of a small WARP client container, whose encrypted transport runs through the host's Mullvad tunnel. See [`docker/cloudflare-egress/`](../docker/cloudflare-egress/README.md).
- **One DNS server for the LAN.** AdGuard Home answers every client, and the gateway blocks the ways around it. The host itself resolves through the VPN, so a stopped AdGuard container cannot take the host's own DNS with it. See [network](network.md#dns).
- **IPv6 is off** on the host and the gateway, and checked: no global address, no route.
- **Torrent traffic is bound twice.** qBittorrent is pinned to the WireGuard interface on top of the host-wide lockdown. See [VPN kill switch](../security/vpn-killswitch.md).

## Storage

| Mount | Type | Holds |
|---|---|---|
| `/` | NVMe SSD, 512 GB | OS, container runtime, logs, `${APPDATA_DIR}` (configuration and databases) |
| `${STORAGE_DIR}` | 4 TB HDD | Photos, Nextcloud data, downloads, transcoder cache, local archives |
| `${MEDIA_DIR}` | 4 TB HDD | Films, series, music, books, and the restic repository |

The data disks are mounted by UUID. The services that write to them start only after a boot guard has confirmed that both are present, because an empty mount point must never be mistaken for an empty library.

Backups cross the disks on purpose: the SSD and the storage disk are backed up to the media disk every night. Details, and the risk that remains, are in [disaster recovery](disaster-recovery.md).

## How a request travels

```mermaid
flowchart LR
    LAN[LAN client] -->|HTTPS| NPM[Nginx Proxy Manager]
    CF[Cloudflare Access] -->|tunnel| CFD[cloudflared] -->|HTTPS| NPM
    NPM --> Media[Jellyfin · Seerr · *arr]
    NPM --> Files[Immich · Nextcloud]
    NPM --> Ops[Homepage · Grafana · Uptime Kuma]
    Media & Files --> GPU{RTX 2060}
    Files --> DB[(Postgres · Redis · Valkey)]
```

From outside, the login comes before the homelab does:

```mermaid
sequenceDiagram
    participant U as User (away from home)
    participant CF as Cloudflare edge
    participant ID as Identity provider
    participant CFD as cloudflared (host)
    participant NPM
    participant App

    Note over CFD,CF: Tunnel opened outbound: WARP sidecar → Mullvad → Cloudflare
    U->>CF: GET https://app.example.com
    CF->>ID: Not signed in
    ID-->>U: Login with 2FA
    U->>ID: Credentials
    ID-->>CF: Allowed
    CF->>CFD: Request over the existing tunnel
    CFD->>NPM: HTTPS (certificate verified)
    NPM->>App: Proxy
    App-->>U: Response
```

Public hostnames resolve to Cloudflare, never to the home address. Cloudflare sends an e-mail when the tunnel goes down or degrades, which is the one alert that does not depend on the host being alive.

## Who may talk to Docker

The Docker socket is root on the host, so nothing gets it raw:

| Path | Network | Members | Allows |
|---|---|---|---|
| `docker-proxy` | `socket-ro` | Homepage, Dozzle, diun, Watchtower, cAdvisor, Alloy | Reading containers, images, events and logs |
| `docker-proxy-rw` | `socket-rw` (`internal`) | Portainer | Writing, too |
| `containerd-proxy` | none, a shared Unix socket | cAdvisor | One call: `Containers/Get` |

"Read-only" is not the same as harmless: `docker inspect` shows a container's environment variables to every member of `socket-ro`. That is an accepted risk, and the reason the member list is short. How this layout came about: [a read-only socket is not read-only](lessons-learned.md#a-read-only-socket-is-not-read-only).

## Where logs and metrics go

```mermaid
flowchart LR
    J[systemd journal] --> Alloy
    D[Container output] -->|docker-proxy| Alloy
    Alloy --> Loki[(Loki, 30 days)]
    E[node-exporter · cAdvisor · GPU exporter] --> Prom[(Prometheus, 90 days)]
    Loki & Prom --> Grafana
```

Loki has no login of its own, so it sits on an `internal` network with only Alloy and Grafana. See [observability](observability.md).

## Why a single host

A second machine would buy redundancy at the cost of another OS to patch, another firewall to audit and another set of backups to verify. Here:

- The workload fits. CPU rarely passes 30 %, and the GPU works only during transcodes and photo indexing. Memory is the tight resource, which is why the heavy services carry `mem_limit`.
- The failure mode is acceptable. Media is replaceable, everything else has a nightly snapshot on another disk, and external access going down is an inconvenience.
- The hypervisor that briefly sat underneath was removed [for the same reason](decisions.md#platform-bare-metal-after-a-hypervisor-detour).

If this ever needs high availability, the cleanest path is a cold spare that can take the latest snapshot, not an orchestration layer.
