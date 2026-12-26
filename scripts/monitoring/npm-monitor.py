#!/usr/bin/env python3
"""
npm-monitor.py — Tails Nginx Proxy Manager access logs and pushes ntfy alerts on:
  - Path scans (recon for /.env, /wp-admin, /.git, /actuator, etc.)
  - 401/403/404 spam from a single IP (>= 5 within 60s)
  - Suspicious user agents (sqlmap, nikto, masscan, nmap, gobuster, ...)

Run as a long-lived systemd service (npm-monitor.service). Per-IP cooldown of
10 minutes keeps notifications quiet during a sustained scan.
"""
import ipaddress
import os
import re
import subprocess
import sys
import time
from collections import defaultdict, deque
from pathlib import Path

# Host path to NPM access logs — adjust via env if your APPDATA layout differs
HOST_LOG_DIR = os.environ.get(
    "NPM_LOG_DIR",
    f"{os.environ.get('APPDATA_DIR', '/srv/appdata')}/npm/data/logs",
)
NTFY_TOPIC = os.environ.get("NTFY_TOPIC", "homelab-alerts")
NTFY_TOKEN = os.environ.get("NTFY_TOKEN", "")

SUSPECT_PATHS = re.compile(
    r"/(\.env|\.git|\.aws|\.ssh|wp-admin|wp-login|phpmyadmin|"
    r"admin/config|administrator|owa|exchange|api/v1/auth|"
    r"console/|manager/|jenkins|jmx-console|solr|"
    r"actuator|console/login|cgi-bin|"
    r"\.well-known/openid|server-status|server-info)",
    re.IGNORECASE,
)
SUSPECT_AGENTS = re.compile(
    r"(sqlmap|nikto|masscan|nmap|gobuster|dirb|wpscan|hydra|"
    r"acunetix|netsparker|burpsuite|nessus|qualys|zgrab|nuclei)",
    re.IGNORECASE,
)
LAN_PREFIX = ("192.168.", "172.16.", "172.17.", "172.18.", "172.19.",
              "172.20.", "172.21.", "172.22.", "10.", "127.")

FAIL_TRACKER = defaultdict(deque)
SCAN_THRESHOLD = 5
SCAN_WINDOW = 60
NOTIFIED_IPS: dict[str, float] = {}
NOTIFY_COOLDOWN = 600  # 10 min cooldown per IP

# Scans of public services are background noise, not an emergency: at most this
# many pushes an hour, the rest are only logged.
MAX_PER_HOUR = 6
SENT_TIMES: deque = deque()

# Log-only until NPM_MONITOR_PUSH=1 is set in the unit, so the thresholds can be
# judged against real traffic before they start making noise.
PUSH = os.environ.get("NPM_MONITOR_PUSH") == "1"

# NPM's `proxy` log format:
#   [time] cache upstream-status status - METHOD scheme host "path"
#   [Client addr] [Length n] [Gzip x] [Sent-to target] "user agent" "referer"
LOG_RE = re.compile(
    r'^\[[^\]]*\] \S+ \S+ (?P<status>\d{3}) - (?P<method>\S+) (?P<scheme>\S+) (?P<host>\S+) '
    r'"(?P<path>[^"]*)" \[Client (?P<addr>[^\]\s]+)\] \[Length [^\]]*\] \[Gzip [^\]]*\] '
    r'\[Sent-to [^\]]*\] "(?P<ua>[^"]*)"'
)

# Behind a tunnel, NPM's client address is always the tunnel container. This
# optional extra log carries Cloudflare's CF-Connecting-IP. Add to http_top.conf:
#   log_format tunnelclient '[$time_local] - $upstream_status $status - '
#     '$request_method $scheme $host "$request_uri" [Client $remote_addr] '
#     '[CF $http_cf_connecting_ip] [Length $body_bytes_sent] "$http_user_agent"';
# and to server_proxy.conf:
#   access_log /data/logs/tunnel-client_access.log tunnelclient;
TUNNEL_LOG = "tunnel-client_access.log"
TUNNEL_RE = re.compile(
    r'^\[[^\]]*\] \S+ \S+ (?P<status>\d{3}) - (?P<method>\S+) (?P<scheme>\S+) (?P<host>\S+) '
    r'"(?P<path>[^"]*)" \[Client (?P<addr>[^\]\s]+)\] \[CF (?P<cf>[^\]]*)\] \[Length [^\]]*\] '
    r'"(?P<ua>[^"]*)"'
)
DOCKER_NET = ipaddress.ip_network("172.16.0.0/12")

# Lines that do not parse are counted, so a changed log format shows up in the
# journal instead of silencing the monitor.
STATS = {"lines": 0, "unparsed": 0}
STATS_EVERY = 500


def get_ntfy_ip() -> str:
    try:
        return subprocess.check_output(
            ["docker", "inspect", "ntfy", "--format",
             "{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}"],
            timeout=5,
        ).decode().strip()
    except Exception:
        return ""


def notify(title: str, msg: str, priority: str = "high",
           tags: str = "warning,detective") -> None:
    now = time.time()
    while SENT_TIMES and now - SENT_TIMES[0] > 3600:
        SENT_TIMES.popleft()
    if len(SENT_TIMES) >= MAX_PER_HOUR:
        print(f"[muted] {title} | {msg!r}", flush=True)
        return
    SENT_TIMES.append(now)
    if not PUSH:
        print(f"[would push] {title} | {msg!r}", flush=True)
        return
    ip = get_ntfy_ip()
    if not ip:
        print("[notify error] ntfy container not found", flush=True)
        return
    # The token goes in on stdin: arguments are visible in the process list.
    auth = f"Authorization: Bearer {NTFY_TOKEN}\n" if NTFY_TOKEN else ""
    try:
        r = subprocess.run(
            ["curl", "-sf", "--max-time", "10", "-H", "@-",
             "-H", f"Title: {title}",
             "-H", f"Priority: {priority}",
             "-H", f"Tags: {tags}",
             "-d", msg, f"http://{ip}/{NTFY_TOPIC}"],
            input=auth, text=True, check=False, timeout=15,
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
        )
        print(f"[notify] {title}" if r.returncode == 0
              else f"[notify error] curl exit {r.returncode}: {title}", flush=True)
    except Exception as e:
        print(f"[notify error] {e}", flush=True)


def is_lan(ip: str) -> bool:
    return any(ip.startswith(p) for p in LAN_PREFIX)


def cooldown_ok(ip: str) -> bool:
    now = time.time()
    last = NOTIFIED_IPS.get(ip, 0)
    if now - last < NOTIFY_COOLDOWN:
        return False
    NOTIFIED_IPS[ip] = now
    return True


def client_address(addr: str, cf: str) -> str:
    """The visitor's address. CF-Connecting-IP counts only when the request came
    from the Docker network, so a LAN client cannot fake one with its own header."""
    try:
        if ipaddress.ip_address(addr) in DOCKER_NET:
            return str(ipaddress.ip_address(cf.strip()))
    except ValueError:
        pass
    return addr


def process_line(line: str) -> None:
    m = TUNNEL_RE.search(line) or LOG_RE.search(line)
    STATS["lines"] += 1
    if not m:
        STATS["unparsed"] += 1
    if STATS["lines"] % STATS_EVERY == 0:
        print(f"[stats] {STATS['lines']} lines, {STATS['unparsed']} unparsed", flush=True)
        if STATS["unparsed"] > STATS["lines"] // 2:
            print("[warning] most lines do not parse: has NPM changed its log format?",
                  flush=True)
    if not m:
        return
    d = m.groupdict()
    addr = client_address(d["addr"], d.get("cf") or "")
    if is_lan(addr):
        return  # ignore internal traffic
    status = int(d["status"]) if d["status"].isdigit() else 0
    path, ua, host = d["path"], d["ua"], d["host"]

    if SUSPECT_AGENTS.search(ua):
        if cooldown_ok(addr):
            notify(
                f"Suspect UA: {addr}",
                f"Host: {host}\nUA: {ua[:100]}\nPath: {path[:80]}",
                priority="urgent",
                tags="rotating_light,detective,warning",
            )
        return

    if SUSPECT_PATHS.search(path):
        if cooldown_ok(addr):
            notify(
                f"Path scan: {addr}",
                f"Host: {host}\nPath: {path[:120]}\nStatus: {status}",
                priority="urgent",
                tags="rotating_light,warning,detective",
            )
        return

    if status in (401, 403, 404):
        now = time.time()
        dq = FAIL_TRACKER[addr]
        dq.append(now)
        while dq and now - dq[0] > SCAN_WINDOW:
            dq.popleft()
        if len(dq) >= SCAN_THRESHOLD and cooldown_ok(addr):
            notify(
                f"Error spam: {addr}",
                f"{len(dq)}x {status} within {SCAN_WINDOW}s\n"
                f"Latest path: {path[:100]}",
                priority="high",
                tags="warning,detective",
            )


def find_proxy_logs() -> list[str]:
    # Every proxy host writes to the tunnel log, so it is enough on its own.
    tunnel = Path(HOST_LOG_DIR) / TUNNEL_LOG
    if tunnel.exists():
        return [str(tunnel)]
    return [str(f) for f in Path(HOST_LOG_DIR).glob("proxy-host-*_access.log")]


def main() -> None:
    logs = find_proxy_logs()
    if not logs:
        print(f"[error] no NPM logs found under {HOST_LOG_DIR}", file=sys.stderr)
        sys.exit(1)
    print(f"[start] tailing {len(logs)} log files, push {'on' if PUSH else 'off (log only)'}",
          flush=True)

    # The unit runs as root with NoNewPrivileges, where sudo refuses to start.
    tail = ["tail", "-F", "-n", "0", *logs]
    proc = subprocess.Popen(
        tail if os.geteuid() == 0 else ["sudo", "-n", *tail],
        stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True,
    )
    try:
        assert proc.stdout is not None
        for line in proc.stdout:
            line = line.strip()
            if not line or line.startswith("==>"):
                continue
            try:
                process_line(line)
            except Exception as e:
                print(f"[parse error] {e}", flush=True)
    except KeyboardInterrupt:
        proc.terminate()


if __name__ == "__main__":
    main()
