# Security model

Defense in depth: every layer assumes that the one above it has already failed.

## Threat model

What this setup defends against:

- **Scanning and exploitation from the internet.** External access rides an outbound tunnel behind Cloudflare Access. No port is forwarded.
- **A compromised container.** `no-new-privileges` everywhere, no privileged containers, and no raw Docker or containerd socket.
- **A VPN drop.** The whole host is in lockdown mode, so nothing falls back to the ISP. The torrent client is also bound to the VPN interface.
- **DNS leaks.** One filtered resolver for the LAN, with the ways around it blocked at the gateway.
- **Brute force.** SSH takes keys only, from admin addresses only, with fail2ban behind it.
- **Silent failure.** Disks, backups, updates and the alerting itself are all watched.

Out of scope: state-level adversaries, physical access, and a supply-chain attack on a container image beyond what pinning and rollback can limit.

## STRIDE

The attack surface mapped against [Microsoft's STRIDE model](https://learn.microsoft.com/en-us/azure/security/develop/threat-modeling-tool-threats), with the risk that is left and accepted.

| Category | Threat | Mitigation | Residual risk |
|---|---|---|---|
| **S**poofing | Someone poses as a legitimate user | Cloudflare Access with one allowed identity and 2FA | Takeover of that identity |
| **S**poofing | A rogue device on the LAN | SSH keys only; every service has its own login; guests are on an isolated VLAN | A device on the main network can see the dashboards |
| **T**ampering | A malicious or broken image | Low-risk services update themselves, are checked and roll back on failure; stateful services are updated by hand; self-built images pin their base by digest and packages by SHA-256 | A compromised upstream release that still looks healthy |
| **T**ampering | Changed configuration or secrets | Secrets never committed; `file-watcher` alerts on SSH, sudo, cron and key files; backups verified weekly | Root on the host bypasses this, and the backups are the last line |
| **R**epudiation | An action leaves no trace | Journal and container logs in Loki for 30 days; sudo and SSH logged with their origin | Logs live on the same host as what they describe |
| **I**nformation disclosure | The ISP or an observer sees traffic | The server exits through Mullvad in lockdown mode; IPv6 off | Cloudflare terminates TLS for external access |
| **I**nformation disclosure | A secret shows up in a log or a process list | Tokens go to `curl` on stdin, never as arguments | Members of `socket-ro` can read other containers' environment through `docker inspect` |
| **D**enial of service | Login floods | No open port to flood; Cloudflare absorbs volume | Losing the internet line |
| **D**enial of service | One container eats the host | `mem_limit` on the 23 services here that can balloon; crash loops and out-of-memory kills alert | The rest run without a cap, with a 2 GB swap file as buffer |
| **E**levation of privilege | Container escape | `no-new-privileges` on 49 of 49; 0 privileged; three added capabilities in total; sockets only through proxies | A 0-day in the kernel or in Docker |
| **E**levation of privilege | A user account becomes root | Key-only SSH from known addresses; every sudo is logged and unexpected ones alert; security updates install themselves | Theft of the SSH key together with an admin address |

## Layers

### 1. Perimeter

| Control | Implementation |
|---|---|
| Gateway | 0 port forwards, UPnP off, IPv6 off, intrusion prevention in blocking mode |
| External access | Cloudflare Tunnel and Access; the tunnel is opened outbound, from inside the VPN |
| DNS | AdGuard Home only; 53 and 853 blocked for everything else ([network](network.md#dns)) |
| VPN egress | Mullvad WireGuard in lockdown mode, nftables policies `drop` |

The kill switch is tested, not assumed. `vpn-killswitch-check.sh` asks an outside service which exit the host and the torrent client actually use, and fails unless both are Mullvad:

<p align="center">
  <img src="img/vpn-killswitch.gif" alt="vpn-killswitch-check with the tunnel up, then after mullvad disconnect nothing gets out, then mullvad connect" width="900"/>
  <br/>
  <sub>Synthetic demo from <code>scripts/demo/</code>, not a live capture.</sub>
</p>

### 2. Host

| Control | Implementation |
|---|---|
| Firewall | UFW: deny incoming, deny routed; only admin addresses reach SSH and admin ports |
| SSH | Keys only, root login off, explicit user list |
| Brute force | fail2ban, jail `sshd` |
| Patching | Ubuntu security updates unattended, except the GPU driver, which must be followed by a reboot; a weekly reboot only when one is needed and backups, VPN and disks are in order |
| Malware | Weekly rkhunter and chkrootkit |

### 3. Containers

| Control | Implementation |
|---|---|
| Privileges | `no-new-privileges:true` on every service; no privileged container |
| Capabilities | `NET_ADMIN` for the tunnel sidecar, `SYS_RAWIO` for SMART, `SETGID` for the containerd filter |
| Docker API | Two socket proxies, one read-only and one for Portainer alone; containerd through a filter that allows one call ([architecture](architecture.md#who-may-talk-to-docker)) |
| Ports | Bound to `${LAN_IP}`, never to `0.0.0.0`; services that need no port publish none |
| Secrets | In `.env`, never inline and never committed |
| Updates | See [decisions](decisions.md#updates-automatic-where-a-rollback-is-cheap) |

### 4. Applications

| Control | Implementation |
|---|---|
| Login | Cloudflare Access from outside; a separate password per service inside |
| Backup | Encrypted nightly snapshots on another disk, tested by restoring ([disaster recovery](disaster-recovery.md)) |
| Downloads | qBittorrent skips executables, scripts, archives and disk images; a media download should never contain one |

## Alerting

Periodic checks answer "is anything broken?". They are the wrong tool for "someone just logged in". So the event sources push within seconds, on top of the healthcheck.

| Source | Event | Reaches the phone |
|---|---|---|
| `ssh-login-notify` | SSH login | Any login that is not the operator from a known address |
| `sudo-notify` | Interactive sudo | Any other user than the operator |
| `fail2ban-notify` | Address banned | Always |
| `file-watcher` | Change in SSH, sudo, cron or key files | Always |
| `docker-watcher` | Container killed or out of memory | Out of memory at once; a crash only if it is still down after 25 s |
| `npm-monitor` | Path scans, error floods, scanner user agents | Capped at a few an hour, the rest is logged |

The operator's own logins used to push too. That trained exactly one habit, swiping the notification away, so they are logged now and [no longer interrupt](observability.md#what-reaches-the-phone).

## Where logs end up

| Source | Destination | Kept |
|---|---|---|
| Everything in the journal: SSH, sudo, UFW, systemd | journald, and Loki through Alloy | 2 GB locally, 30 days in Loki |
| Container output | Docker, and Loki through Alloy | 3 × 10 MB per container, 30 days in Loki |
| Proxy access logs | Nginx Proxy Manager, read by `npm-monitor` | rotated by the proxy |
| SMART | Scrutiny | history in its own database |

## If something looks wrong

- **An SSH login nobody made:** end the session (`pkill -KILL -u <user>`), rotate the key, then read `last` and `journalctl _COMM=sshd`.
- **A suspected VPN drop:** run `vpn-killswitch-check.sh`. *Connected* [is a claim, not a test](lessons-learned.md#a-fail-closed-guard-that-closed-too-late).
- **A suspected container compromise:** stop it, copy `${APPDATA_DIR}/<service>`, search its logs in Loki, and rebuild from the image.
- **A disk warning:** run a long SMART test and order the replacement before the failure, not after.

Longer versions are in the [runbook](runbook.md). For a new host, start from the [hardening checklist](../security/hardening-checklist.md).
