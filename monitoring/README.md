# Observability stack

Metrics (Prometheus and three exporters), logs (Loki and Alloy) and Grafana,
running as containers in `docker/compose.yml`. This directory holds their
**configuration and the provisioned dashboard**; at deploy time the files are
copied into the live appdata tree. The design is in
[observability](../docs/observability.md).

<p align="center">
  <img src="../docs/img/grafana-overview.png" alt="Grafana Homelab Overview with host stats, CPU and memory over 24 hours, top containers by memory and CPU, GPU load with NVENC sessions, temperatures, disk throughput, filesystems and network" width="900"/>
</p>

> Captured on 2026-12-26 from the published JSON, with real data from the last
> 24 hours. The `exclude` constant hides one personal service from the top
> lists; nothing else was edited.

## Layout

```text
monitoring/
├── prometheus.yml.example                 → ${APPDATA_DIR}/prometheus/config/prometheus.yml
├── loki/loki.yml                          → ${APPDATA_DIR}/loki/config/
├── alloy/config.alloy                     → ${APPDATA_DIR}/alloy/config/
├── grafana/
│   ├── provisioning/
│   │   ├── datasources/*.yml              → ${APPDATA_DIR}/grafana/provisioning/datasources/
│   │   └── dashboards/default.yml         → ${APPDATA_DIR}/grafana/provisioning/dashboards/
│   └── dashboards/
│       └── homelab-overview.json          → ${APPDATA_DIR}/grafana/dashboards/
└── README.md
```

## First-run

```bash
mkdir -p ${APPDATA_DIR}/{prometheus,loki,alloy}/{config,data} \
         ${APPDATA_DIR}/grafana/{data,dashboards} \
         ${APPDATA_DIR}/grafana/provisioning/{datasources,dashboards}

# Prometheus config
cp monitoring/prometheus.yml.example \
   ${APPDATA_DIR}/prometheus/config/prometheus.yml

# Loki and Alloy
cp monitoring/loki/loki.yml       ${APPDATA_DIR}/loki/config/
cp monitoring/alloy/config.alloy  ${APPDATA_DIR}/alloy/config/

# Grafana provisioning (datasources + dashboard loader)
cp -r monitoring/grafana/provisioning/* \
   ${APPDATA_DIR}/grafana/provisioning/

# Grafana dashboards (file-provider auto-loads anything under here)
cp monitoring/grafana/dashboards/*.json \
   ${APPDATA_DIR}/grafana/dashboards/

# Grafana writes as UID 472, Prometheus as 65534, Loki as 10001
sudo chown -R 472:472   ${APPDATA_DIR}/grafana
sudo chown -R 65534:65534 ${APPDATA_DIR}/prometheus
sudo chown -R 10001:10001 ${APPDATA_DIR}/loki/data

docker compose up -d prometheus loki alloy grafana \
  node-exporter nvidia-gpu-exporter containerd-proxy cadvisor
```

Login at `http://${LAN_IP}:3001` with `GRAFANA_ADMIN_USER` /
`GRAFANA_ADMIN_PASSWORD` from `.env`. The "Homelab Overview"
dashboard appears under Dashboards automatically. Three hidden constants
adapt it to your host: `media_mount` and `storage_mount` (the two data
disks) and `exclude` (a regex of containers to keep out of the top lists).

## Notes & gotchas

- **Retention** defaults to `90d` (set via `PROMETHEUS_RETENTION` in `.env`).
  At ~15s scrape interval expect ~2–3 GB of TSDB on disk for that window.
- **Scrape interval** is 15 s (global). Bumping below 10 s buys little
  resolution while doubling RAM/CPU on Prometheus.
- **Loki rejects old lines.** The Docker socket proxy closes a quiet log stream
  after 10 minutes, and on reconnect the last lines are sent again, however old
  they are. `config.alloy` drops everything older than 24 hours before Loki has
  to refuse it. The price: after an outage longer than a day, Alloy does not
  catch up on what came before.
- **`unexpected EOF` from Alloy** every ten minutes is the same proxy timeout.
  Alloy reconnects and nothing is lost.
- **Validate before a restart:**
  `docker exec alloy /bin/alloy validate /etc/alloy/config.alloy`.
- **GPU exporter** needs `runtime: nvidia` and the NVIDIA Container
  Toolkit on the host. Without a GPU, drop both the exporter and the
  `nvidia-gpu` scrape job — the dashboard panels degrade gracefully (no
  data) instead of breaking.
- **Disks are matched by mount point, not by `sdX` name.** The disk panels
  join `node_disk_*` to `node_filesystem_*` through the device label, so a
  reordered `sda`/`sdb` after a reboot cannot swap the legends.
- **cadvisor** is heavy with its defaults. Here it runs with
  `--housekeeping_interval=30s` and only the metric groups the dashboard uses,
  which keeps it around 65 MB of memory.
- **Reload Prometheus without restart** —
  `curl -X POST http://${LAN_IP}:9090/-/reload` after editing
  `prometheus.yml`.
- **Dashboard constants** `media_mount`, `storage_mount` and `exclude`
  are hidden template variables. Change their `query` values in the JSON
  to match your host before provisioning.
