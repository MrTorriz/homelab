#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────
# healthcheck.sh — verify the homelab is healthy, alert on drift
#
# Runs every 15 min via cron. Checks:
#   1. Every expected container is running
#   2. The host and the torrent client both exit through the VPN
#   3. The watcher services are active and no systemd unit has failed
#   4. External hostnames answer
#   5. Free disk space
#   6. The last successful backups are recent enough
#
# One push when the set of errors changes, a reminder every REMIND_H hours
# while it stays the same, and one when everything is healthy again. The same
# error every 15 minutes trains you to ignore the channel.
# ─────────────────────────────────────────────────────────────
set -uo pipefail

. "$(dirname "$0")/lib.sh"
single_instance

LOG_DIR="${LOG_DIR:-$HOME/logs}"
LOG="${LOG:-$LOG_DIR/healthcheck.log}"
STATE_FILE="${STATE_FILE:-$LOG_DIR/.healthcheck_state}"
DOMAIN="${DOMAIN:-example.com}"
BACKUP_DIR="${BACKUP_DIR:-/mnt/storage/backups}"
MARKER_DIR="${MARKER_DIR:-$LOG_DIR/backup-markers}"
REMIND_H="${REMIND_H:-24}"
mkdir -p "$LOG_DIR"

ERRORS=()

# ── 1. Containers ──
# 48 names = every service in docker/compose.yml (2026-12-26).
EXPECTED=(
  homepage glance glance-amber npm uptime-kuma
  portainer dozzle watchtower diun docker-proxy docker-proxy-rw
  jellyfin sonarr radarr lidarr bazarr prowlarr flaresolverr
  qbittorrent tdarr seerr audiobookshelf
  immich_server immich_machine_learning immich_redis immich_postgres
  nextcloud nextcloud-db nextcloud-redis
  miniflux miniflux-db
  adguardhome glances scrutiny speedtest
  prometheus grafana loki alloy
  node-exporter nvidia-gpu-exporter cadvisor containerd-proxy
  cloudflare-egress cloudflared
  ntfy it-tools drawio
)
# A lookup table instead of `docker ps | grep -qw`: -w treats the hyphen as a
# word boundary, so a running nextcloud-db hid a missing nextcloud. The status
# filter leaves out containers that are stuck in a restart loop.
declare -A RUNNING=()
while IFS= read -r name; do
  [[ -n "$name" ]] && RUNNING["$name"]=1
done < <(docker ps --filter status=running --format '{{.Names}}' 2>/dev/null)

if (( ${#RUNNING[@]} == 0 )); then
  ERRORS+=("docker ps returned nothing: is the daemon down?")
else
  for c in "${EXPECTED[@]}"; do
    [[ -v RUNNING["$c"] ]] || ERRORS+=("container down: $c")
  done
fi

# ── 2. VPN reality-check ──
# Three attempts, because one slow answer from the checker is not an outage.
# No answer is not a proven leak either: with the tunnel down, lockdown mode
# blocks the traffic instead of letting it out.
exit_is_vpn() {  # <command that fetches a URL>; 0 = VPN, 1 = other exit, 2 = no answer
  local answer=""
  for _ in 1 2 3; do
    answer=$("$@" https://am.i.mullvad.net/json 2>/dev/null)
    [[ "$answer" == *'"mullvad_exit_ip":true'* ]] && return 0
    sleep 5
  done
  [[ -z "$answer" ]] && return 2
  return 1
}
exit_is_vpn curl -sf --max-time 10
case $? in
  1) ERRORS+=("VPN: the host does not exit through Mullvad") ;;
  2) ERRORS+=("VPN: the host's exit could not be checked (no answer)") ;;
esac
exit_is_vpn docker exec qbittorrent wget -qO- --timeout=10
case $? in
  1) ERRORS+=("LEAK: the torrent client does not exit through Mullvad") ;;
  2) ERRORS+=("VPN: the torrent client's exit could not be checked (no answer)") ;;
esac

# ── 3. Watchers and failed units ──
for unit in docker-watcher file-watcher npm-monitor; do
  [[ "$(systemctl is-active "$unit" 2>/dev/null)" == active ]] || ERRORS+=("systemd: $unit is not active")
done
failed=$(systemctl --failed --no-legend --plain 2>/dev/null | awk '{print $1}' | paste -sd ' ' -)
[[ -n "$failed" ]] && ERRORS+=("systemd: failed units: $failed")
# The user's own units live in a separate systemd instance that the line above
# cannot see. Cron sets no XDG_RUNTIME_DIR, and without it --user never answers.
if user_failed=$(XDG_RUNTIME_DIR="/run/user/$(id -u)" systemctl --user --failed --no-legend --plain 2>/dev/null); then
  user_failed=$(awk 'NF {print $1}' <<<"$user_failed" | paste -sd ' ' -)
  [[ -n "$user_failed" ]] && ERRORS+=("systemd: failed user units: $user_failed")
else
  ERRORS+=("systemd: could not read the user's units")
fi

# ── 4. External reachability ──
for host in homepage npm jellyfin immich adguard ntfy; do
  url="https://${host}.${DOMAIN}"
  code=$(curl -sk --max-time 8 -o /dev/null -w '%{http_code}' "$url")
  [[ "$code" =~ ^(200|301|302|401)$ ]] || ERRORS+=("$url returned ${code:-000}")
done

# ── 5. Disk space ──
# A media disk is meant to be nearly full; the system disk is not.
while read -r mount used; do
  free=$(( 100 - used ))
  if (( free < 5 )); then
    ERRORS+=("disk $mount has ${free}% left")
  elif [[ "$mount" == / ]] && (( free < 10 )); then
    ERRORS+=("system disk has ${free}% left")
  fi
done < <(df --output=target,pcent / /mnt/media /mnt/storage 2>/dev/null \
            | tail -n +2 | tr -d '%')

# ── 6. Backups ──
# A job that never starts sends no error of its own, so age is what counts.
newest=$(find "$BACKUP_DIR" -maxdepth 1 -name 'appdata_backup_*.tar.gz' -printf '%T@\n' 2>/dev/null \
           | sort -n | tail -1)
if [[ -z "$newest" ]]; then
  ERRORS+=("backup: no appdata archive in $BACKUP_DIR")
elif (( ($(date +%s) - ${newest%.*}) / 3600 > 25 )); then
  ERRORS+=("backup: the newest appdata archive is from $(date -d "@${newest%.*}" '+%Y-%m-%d %H:%M')")
fi
declare -A MAX_AGE_H=([restic]=36 [restic_check]=192 [restore_test]=960)
for job in restic restic_check restore_test; do
  marker="$MARKER_DIR/.last_successful_${job}"
  if [[ ! -f "$marker" ]]; then
    ERRORS+=("backup: $job has never succeeded")
  elif (( ($(date +%s) - $(stat -c %Y "$marker")) / 3600 > MAX_AGE_H[$job] )); then
    ERRORS+=("backup: $job last succeeded $(date -r "$marker" '+%Y-%m-%d %H:%M')")
  fi
done

# ── Report ──
# State file: line 1 = time of the last push, the rest = the errors it carried.
now=$(date +%s)
if (( ${#ERRORS[@]} == 0 )); then
  echo "$(date -Iseconds) OK" >> "$LOG"
  if [[ -s "$STATE_FILE" ]]; then
    ntfy_send "Homelab: all clear" "Resolved:
$(tail -n +2 "$STATE_FILE")" low white_check_mark && : > "$STATE_FILE"
  fi
  log_rotate "$LOG" 1000
  exit 0
fi

msg=$(printf '%s\n' "${ERRORS[@]}")
echo "$(date -Iseconds) FAIL: ${msg//$'\n'/; }" >> "$LOG"
last_msg="" last_push=0
if [[ -s "$STATE_FILE" ]]; then
  last_push=$(head -1 "$STATE_FILE")
  last_msg=$(tail -n +2 "$STATE_FILE")
fi
if [[ "$msg" != "$last_msg" ]]; then
  ntfy_send "Homelab: ${#ERRORS[@]} problem(s)" "$msg" high warning \
    && printf '%s\n%s\n' "$now" "$msg" > "$STATE_FILE"
elif (( now - last_push >= REMIND_H * 3600 )); then
  ntfy_send "Homelab: still ${#ERRORS[@]} problem(s)" "$msg" default warning,hourglass \
    && printf '%s\n%s\n' "$now" "$msg" > "$STATE_FILE"
fi
log_rotate "$LOG" 1000
exit 1
