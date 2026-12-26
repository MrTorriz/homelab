#!/usr/bin/env bash
# docker-cleanup.sh — weekly removal of unused images, networks and build cache.
#
# Never `docker system prune -af --volumes`: that also deletes stopped
# containers and the volumes behind them. A service that had stopped on its own
# disappeared that way, image and all, and the healthcheck could only say it
# was gone. Stopped containers are reported here, never removed.
#
# Rollback images (rollback/<service>:<tag> or <image>:rollback-<version>) are
# kept for ROLLBACK_DAYS after they were tagged. DRY_RUN=1 only lists.
set -uo pipefail
. "$(dirname "$0")/../lib.sh"

LOG_DIR="${LOG_DIR:-$HOME/logs}"
LOG_FILE="$LOG_DIR/docker_cleanup.log"
ROLLBACK_DAYS="${ROLLBACK_DAYS:-14}"
DRY_RUN="${DRY_RUN:-0}"
TIMESTAMP=$(date '+%Y-%m-%d %H:%M')
mkdir -p "$LOG_DIR"

# True when the rollback image is older than ROLLBACK_DAYS. If its age cannot
# be read, it counts as new and stays.
rollback_expired() {
  local tagged epoch
  tagged=$(docker image inspect "$1" --format '{{.Metadata.LastTagTime}}' 2>/dev/null) || return 1
  epoch=$(date -d "${tagged% UTC}" +%s 2>/dev/null) || return 1
  (( epoch > 1700000000 && epoch < $(date +%s) - ROLLBACK_DAYS * 86400 ))
}

{
  echo "─── [$TIMESTAMP] docker-cleanup started (dry run: $DRY_RUN) ───"

  while IFS= read -r ref; do
    [[ -z "$ref" || "$ref" == *"<none>"* ]] && continue
    if [[ "$ref" == rollback/* || "$ref" == *:rollback* ]] && ! rollback_expired "$ref"; then
      echo "keeping rollback image: $ref"
    elif [[ "$DRY_RUN" == 1 ]]; then
      echo "would try to remove: $ref"
    else
      # Without -f, docker refuses to remove an image that any container uses,
      # stopped ones included.
      docker rmi "$ref" 2>&1 | grep -v 'is using its referenced image'
    fi
  done < <(docker images --format '{{.Repository}}:{{.Tag}}')

  if [[ "$DRY_RUN" != 1 ]]; then
    docker image prune -f      # dangling layers only
    docker network prune -f
    docker builder prune -af
  fi
  echo "[$TIMESTAMP] Done"
} >> "$LOG_FILE" 2>&1

stopped=$(docker ps -a --filter status=exited --filter status=created \
  --format '{{.Names}} ({{.Status}})' 2>/dev/null)
if [[ -n "$stopped" ]]; then
  printf '[%s] Stopped containers (left alone):\n%s\n' "$TIMESTAMP" "$stopped" >> "$LOG_FILE"
  [[ "$DRY_RUN" == 1 ]] || ntfy_send "Stopped containers" \
    "Down, and not removed automatically:
$stopped" high warning,whale
fi

log_rotate "$LOG_FILE" 200
