#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────
# update-stable-services.sh — update low-risk containers to their publisher's
# stable tag, one at a time, with a check afterwards and automatic rollback.
#
# Runs from the host's cron (Sunday and Wednesday 03:00 UTC), so no container
# needs write access to Docker; Watchtower stays monitor-only.
#
#   1. Preflight: hold the backup lock, data disks mounted, VPN lockdown on.
#   2. Per service: pull, tag the old image rollback/<service>:previous,
#      recreate that one container.
#   3. Healthy = running, healthcheck green if there is one, and no restart
#      for 30 s. Otherwise the old image goes back under its original tag.
#   4. Failed pulls get one more try at the end: registries are at their
#      busiest on the hour, when everybody's cron jobs start.
#   5. One push: what was updated, or what failed.
#
# Updated by hand instead, after reading the release notes: the reverse proxy,
# DNS, the torrent client, databases and the apps that migrate them, the
# tunnel, the socket proxies and everything pinned to a version or digest.
#
# --check runs the preflight and lists the services, without pulling.
# ─────────────────────────────────────────────────────────────
set -uo pipefail
. "$(dirname "$0")/../lib.sh"

# shellcheck disable=SC2206  # word splitting is the point of the override
SERVICES=(${SERVICES:-
  prowlarr radarr sonarr lidarr bazarr seerr flaresolverr
  jellyfin tdarr audiobookshelf
  homepage glance glance-amber dozzle portainer it-tools drawio speedtest glances
  miniflux grafana loki alloy prometheus node-exporter containerd-proxy diun
  ntfy
})   # ntfy last, so a failure in the others can still be reported

COMPOSE_DIR="${COMPOSE_DIR:-$HOME/docker}"
LOG_DIR="${LOG_DIR:-$HOME/logs}"
LOG_FILE="$LOG_DIR/update_stable_services.log"
BACKUP_LOCK="${BACKUP_LOCK:-/run/lock/backup_pipeline.lock}"
REQUIRED_MOUNTS="${REQUIRED_MOUNTS:-/mnt/storage /mnt/media}"

CHECK_ONLY=false
case "${1:-}" in
  --check) CHECK_ONLY=true ;;
  "") ;;
  *) echo "Usage: $0 [--check]" >&2; exit 2 ;;
esac
mkdir -p "$LOG_DIR"

UPDATED=()
FAILED=()
RETRY=()          # services whose first pull failed
FINAL_PASS=false
WHY=""

compose() { docker compose --project-directory "$COMPOSE_DIR" "$@"; }

vpn_ok() {
  [[ "$(mullvad lockdown-mode get 2>/dev/null)" == *": on"* ]] || return 1
  [[ -z "$(ip -6 route show default)" ]] || return 1
  [[ "$(curl -fsS --max-time 15 https://am.i.mullvad.net/json 2>/dev/null)" == *'"mullvad_exit_ip":true'* ]]
}

preflight() {
  local mount
  # The same lock file as the archive job: never replace a container mid-backup.
  { : >>"$BACKUP_LOCK"; } 2>/dev/null || { WHY="cannot open the backup lock"; return 1; }
  exec 8<"$BACKUP_LOCK"
  flock -w 3600 8 || { WHY="a backup is still running after 60 minutes"; return 1; }
  for mount in $REQUIRED_MOUNTS; do
    mountpoint -q "$mount" || { WHY="$mount is not mounted"; return 1; }
  done
  vpn_ok || { WHY="the VPN, lockdown or IPv6 check failed"; return 1; }
}

healthy() {
  local svc=$1 state restarts
  for _ in {1..18}; do
    state=$(docker inspect --format '{{.State.Status}} {{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}}' "$svc" 2>/dev/null)
    if [[ "$state" == "running healthy" || "$state" == "running none" ]]; then
      restarts=$(docker inspect --format '{{.RestartCount}}' "$svc")
      sleep 30
      [[ "$(docker inspect --format '{{.State.Status}} {{.RestartCount}}' "$svc")" == "running $restarts" ]]
      return
    fi
    sleep 10
  done
  return 1
}

recreate_with() {  # service image-id: recreate and confirm it runs that image
  timeout 300 docker compose --project-directory "$COMPOSE_DIR" up -d --no-deps --pull never "$1" >/dev/null 2>&1 \
    && [[ "$(docker inspect --format '{{.Image}}' "$1")" == "$2" ]] \
    && healthy "$1"
}

update_one() {
  local svc=$1 ref before after out
  ref=$(docker inspect --format '{{.Config.Image}}' "$svc" 2>/dev/null) || { FAILED+=("$svc (not running)"); return; }
  before=$(docker inspect --format '{{.Image}}' "$svc")
  if ! out=$(timeout 900 docker compose --project-directory "$COMPOSE_DIR" pull --quiet "$svc" 2>&1); then
    # Log the reason, but not URL query strings: they can carry signed tokens.
    out=$(tail -n 1 <<<"$out" | sed -E 's/\?[^" ]+/?.../g')
    echo "$svc: pull failed: ${out:0:300}"
    if $FINAL_PASS; then FAILED+=("$svc (pull)"); else RETRY+=("$svc"); fi
    return
  fi
  after=$(docker image inspect --format '{{.Id}}' "$ref") || { FAILED+=("$svc (inspect)"); return; }
  [[ "$before" == "$after" ]] && return

  # docker-cleanup.sh keeps rollback/ images for two weeks.
  docker image tag "$before" "rollback/$svc:previous" || { FAILED+=("$svc (tag)"); return; }
  if recreate_with "$svc" "$after"; then
    UPDATED+=("$svc")
    echo "$svc: ${before:7:12} -> ${after:7:12} OK"
    return
  fi
  echo "$svc: the new image failed the check, rolling back to ${before:7:12}"
  # Move the tag back too, or the next `compose up` returns to the bad image.
  if docker image tag "$before" "$ref" && recreate_with "$svc" "$before"; then
    FAILED+=("$svc (new version rejected, rolled back)")
  else
    FAILED+=("$svc (update AND rollback failed, needs attention)")
  fi
}

main() {
  local svc
  echo "─── [$(date -Iseconds)] update-stable-services (check only: $CHECK_ONLY) ───"
  if ! preflight; then
    echo "ABORTED: $WHY"
    $CHECK_ONLY || ntfy_send "Container updates aborted" "$WHY" high warning
    return 1
  fi
  if $CHECK_ONLY; then
    echo "Preflight passed. Services: ${SERVICES[*]}"
    return 0
  fi
  for svc in "${SERVICES[@]}"; do update_one "$svc"; done
  if (( ${#RETRY[@]} )); then
    echo "Trying again: ${RETRY[*]}"
    FINAL_PASS=true
    sleep 60
    for svc in "${RETRY[@]}"; do update_one "$svc"; done
  fi
  vpn_ok || FAILED+=("VPN check after the updates")
  echo "Updated: ${UPDATED[*]:-none}. Failed: ${FAILED[*]:-none}."
  if (( ${#FAILED[@]} )); then
    ntfy_send "Container updates: ${#FAILED[@]} failed" \
      "Failed: ${FAILED[*]}
Updated: ${UPDATED[*]:-none}" high warning
    return 1
  fi
  (( ${#UPDATED[@]} )) && ntfy_send "Containers updated" "${UPDATED[*]}" low package
  return 0
}

if $CHECK_ONLY; then main; exit; fi
main >>"$LOG_FILE" 2>&1
rc=$?
log_rotate "$LOG_FILE" 500
exit "$rc"
