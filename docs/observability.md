# Observability

How the homelab knows itself. Four layers, each answering its own question:

| Layer | Question | Where |
|---|---|---|
| **Metrics** | What is the host doing, and how has that changed? | Prometheus and Grafana |
| **Logs** | What did it say when it happened? | Loki, Alloy and Grafana |
| **Events** | What just happened that I need to know now? | ntfy alerters in [`scripts/`](../scripts/) |
| **Health** | Is anything broken? | `healthcheck.sh`, Uptime Kuma, Scrutiny |

A healthcheck finds failures, not trends. Nobody notices a GPU getting 4 °C warmer every month until something dies. Metrics show it before it becomes an event, and logs explain it afterwards.

All four run on the host. The one signal that does not is Cloudflare's tunnel-health e-mail, so a dead host is still reported.

## Metrics

<p align="center">
  <img src="img/grafana-overview.png" alt="Grafana Homelab Overview: host stats, CPU and memory, top containers, GPU load with NVENC sessions, temperatures, disks and network" width="900"/>
</p>

Scraped every 15 seconds, kept for 90 days:

| Container | Exports | Notes |
|---|---|---|
| `node-exporter` | CPU, memory, disks, network, uptime | Reads `/proc` and `/sys` |
| `cadvisor` | CPU, memory and I/O per container | No host mounts beyond `/proc` and `/sys`; reads Docker and containerd through proxies |
| `nvidia-gpu-exporter` | GPU power, temperature, load, memory | Degrades cleanly without a GPU |
| `prometheus` | Storage and queries | `PROMETHEUS_RETENTION` sets the 90 days |
| `grafana` | Dashboards | Datasources and dashboard are provisioned from this repo |

### One screen, five questions

[`homelab-overview.json`](../monitoring/grafana/dashboards/homelab-overview.json), 17 panels, last 24 hours:

| Row | Question | Panels |
|---|---|---|
| 1 | Is the box healthy right now? | Uptime, containers, CPU, memory, load, GPU power, CPU and GPU temperature |
| 2 | How was the day? | CPU by mode; memory used, cached and available, with swap as a dashed line |
| 3 | Who is using it? | Top 10 containers by memory and by CPU |
| 4 | Is anything hot or thrashing? | CPU, NVMe and GPU temperature; throughput per disk |
| 5 | Where do space and traffic go? | Used space; physical link against VPN tunnel; GPU, NVENC and NVDEC load |

Three details worth stealing:

- **Disks are named by mount point.** `node_disk_*` only knows `sda` and `sdb`, and those can swap between boots. The panels join on the device label from `node_filesystem_size_bytes`, so the media disk stays the media disk.
- **The VPN is visible.** node-exporter runs in a container network and sees only its own `eth0`. cAdvisor's root cgroup (`id="/"`) reports the host's real interfaces, which puts the physical link and the tunnel side by side.
- **Constants instead of edits.** `media_mount`, `storage_mount` and `exclude` are hidden template variables. A fork changes three values and no queries.

Homepage asks Prometheus directly through `customapi` widgets, one PromQL query per card. Nothing pre-aggregates.

## Logs

Alloy reads the systemd journal and the output of every container and sends both to Loki, which keeps 30 days. Search them in Grafana under *Drilldown → Logs*, or with a query:

```logql
{container="cloudflared"} |= "error"
{job="journal", unit="ssh.service"}
sum by (container) (count_over_time({job="docker"} |~ "(?i)error" [1h]))
```

| Choice | Reason |
|---|---|
| Loki on an `internal` network, no published port | It has no login of its own; only Alloy and Grafana can reach it |
| Containers read through the read-only socket proxy | A log shipper does not need the Docker socket |
| Few labels: `job`, `container`, `unit`, `level` | Labels are the index; searching the text is cheap at this size |
| Known noise dropped in Alloy | One container logged the same harmless warning 2,400 times an hour |
| No alerts on log lines | Events and health already alert. Logs are for finding out why |

Not collected: the gateway's syslog, the audit log and AdGuard's query log.

## Events

<p align="center">
  <img src="img/alerting.gif" alt="Detection layer: the watchers, what is only logged, and the events that reach the phone" width="900"/>
  <br/>
  <sub>Synthetic demo from <code>scripts/demo/</code>; sources are placeholders.</sub>
</p>

Six sources react the moment something happens:

| Source | Trigger | Hook |
|---|---|---|
| `ssh-login-notify` | SSH session opens | PAM |
| `sudo-notify` | Interactive sudo | PAM |
| `fail2ban-notify` | Address banned or unbanned | fail2ban action |
| `file-watcher` | Change in SSH, sudo, cron or key files | inotify, systemd |
| `docker-watcher` | Container dies or runs out of memory | `docker events`, systemd |
| `npm-monitor` | Path scans, error floods, scanner user agents | proxy log, systemd |

The rest run on a schedule:

| Source | When | Purpose |
|---|---|---|
| `healthcheck` | 15 min | Containers, VPN, units, hostnames, disks, backup age |
| `vpn-watchdog` | 15 min | Reconnects a tunnel that passes no traffic |
| `restart-loop-monitor` | 5 min | Flapping containers |
| `temp-monitor` | 30 min | CPU and GPU temperature |
| `restic-backup`, `backup-appdata` | nightly | Backup failed |
| `image-freshness` | daily | Images that wait too long, or whose publisher has gone quiet |
| `update-stable-services` | Sun, Wed | What was updated, what was rolled back |
| `docker-cleanup` | weekly | Stopped containers that someone should look at |
| `weekly-reboot` | weekly | Rebooted, or why not |
| `backup-verify` | weekly | Archives and dumps can be read |
| `cert-expiry` | weekly | Certificates close to expiry |
| `virus-scan` | weekly | rkhunter and chkrootkit findings |
| `security-digest`, `weekly-report`, `storage-report` | weekly | Summaries |

That makes **23 alerters**: 22 scripts share one `ntfy_send` function in `lib.sh`, and `npm-monitor.py` has its own.

### What reaches the phone

Every source *can* push. The rule is that a push should mean "do something":

- **Broken now:** a container down, the tunnel or the VPN dead, a disk past its limit. The same failure is not repeated every 15 minutes; it comes back once a day until it is fixed, and once more when it is.
- **Unexpected access:** a login that is not the operator from a known address, a banned address, a changed key file.
- **Something that stopped happening:** a job that never runs never fails either. The healthcheck looks at the age of the last *success*, not for errors in a log.

Routine is logged, not pushed. The operator's own logins and sudo used to push at low priority, and the only thing they taught was to dismiss notifications without reading.

`docker-watcher` waits 25 seconds before it reports a crash. Most crashes are a restart that Docker handles by itself; the ones that matter are still down after that.

### Locked topics

`ntfy_send` reads a bearer token from the environment and passes it to `curl` on stdin, so it never shows in the process list. The ntfy server denies by default: knowing a topic's name is not enough to publish or read.

## Health

`healthcheck.sh` runs every 15 minutes. The live version makes 76 checks: every expected container and its health state, both Mullvad exits, DNS, failed units in both the system's and the user's systemd, disk space, backup age, SMART and the public path through the tunnel. The published script covers the same areas in fewer lines.

**Uptime Kuma** adds HTTP checks, for the container that reports healthy while the application behind it serves errors. **Scrutiny** follows SMART on all three disks.

## Can the alarms ring?

An alert that cannot fire looks exactly like a system without problems. Several here could not, and each was found by [testing the alarm instead of reading it](lessons-learned.md#the-healthcheck-that-could-not-see-a-missing-container). So every new check is proven twice: once against a healthy system, and once against the fault it is meant to find.

## Why separate layers

Metrics need Prometheus, logs need Loki, events need systemd and ntfy, health needs cron. If one breaks, the others still work. The last thing they share is the host itself, which is why the e-mail from Cloudflare matters more than its simplicity suggests. A probe on a separate machine would be the next step.
