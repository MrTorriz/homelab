#!/usr/bin/env bash
# docker-watcher.sh — stream Docker events, push ntfy when a container crashes.
# Runs as a service (../systemd/docker-watcher.service). It only reports;
# restarting is left to each container's restart policy, and a container that
# keeps flapping is caught by restart-loop-monitor.sh.
#
# A `die` event alone does not mean something is broken: every image update and
# every `docker restart` sends one. So the alert waits GRACE seconds and is
# dropped if the container is running again, or if it no longer exists (a crash
# leaves the container behind in `exited`; --rm and `docker rm` do not). The
# exit code cannot tell them apart: 137 is both an OOM kill and a plain
# `docker stop` of a process that ignores SIGTERM. An `oom` event always alerts.
#
# At most one alert per container per THROTTLE seconds. Without a ceiling, one
# container in a restart loop produced 1,434 alerts a day.
set -uo pipefail
. "$(dirname "$0")/../lib.sh"

GRACE="${GRACE:-25}"
THROTTLE="${THROTTLE:-900}"
IGNORE_CONTAINERS=('watchtower')
RENAMED='^[0-9a-f]{12}_'   # an updater's name for the container it replaces

declare -A LAST=()

log() { echo "[$(date '+%Y-%m-%d %H:%M:%S')] $*"; }

alert() {  # name event epoch exit-code detail
  log "ALERT: $1 -> $2 (exit ${4:-?})"
  ntfy_send "Docker: $1 $2" "Container: $1
Event: $2 (exit ${4:-?})
Time: $(date -d "@$3" '+%H:%M:%S')
$5" high warning,whale || log "push failed for $1"
}

# Runs in the background so the wait never blocks the event stream.
handle_die() {
  local name=$1 ts=$2 code=$3 id=$4
  sleep "$GRACE"
  if [[ "$(docker ps --format '{{.Names}}' --filter status=running --filter "name=^${name}$" 2>/dev/null)" == "$name" ]]; then
    log "$name came back after exit ${code:-?}, no alert"
  elif ! docker inspect --type container "$id" >/dev/null 2>&1; then
    log "$name was removed after exit ${code:-?}, no alert"
  else
    alert "$name" die "$ts" "$code" "Still down after ${GRACE}s"
  fi
}

log "docker-watcher started, listening for die and oom"

# Process substitution, not a pipe: the loop runs in this shell, so the
# throttle table survives between events.
while read -r name action nano id code; do
  for ignored in "${IGNORE_CONTAINERS[@]}"; do
    [[ "$name" == "$ignored" ]] && continue 2
  done
  [[ "$name" =~ $RENAMED ]] && continue
  [[ "$code" == "<no value>" ]] && code=""   # oom events carry no exit code

  ts=$(( nano / 1000000000 ))
  now=$(date +%s)
  if (( now - ${LAST[$name]:-0} < THROTTLE )); then
    log "$name -> $action suppressed, handled less than ${THROTTLE}s ago"
    continue
  fi
  LAST[$name]=$now

  if [[ "$action" == oom ]]; then
    alert "$name" oom "$ts" "$code" "The container hit its memory limit"
  else
    handle_die "$name" "$ts" "$code" "$id" &
  fi
done < <(docker events --filter event=die --filter event=oom \
  --format '{{.Actor.Attributes.name}} {{.Action}} {{.TimeNano}} {{.Actor.ID}} {{.Actor.Attributes.exitCode}}')
# docker events ended: fail, so systemd starts the watcher again.
exit 1
