#!/usr/bin/env bash
# file-watcher.sh — inotify alerts for changes to accounts, keys, sudoers,
# cron and systemd units. Runs as a service: ../systemd/file-watcher.service.
#
# Single files are watched through their parent directory. useradd, passwd,
# visudo and ssh-copy-id write a new file and rename it over the old one; a
# watch on the file itself follows the old inode and never sees the change.
#
# Kept quiet on purpose: no ATTRIB events (chmod, chown, touch), no editor or
# dpkg temp files, no `systemctl enable` symlinks, and at most one push per
# file every COOLDOWN seconds. The crontab spool is logged but never pushed.
set -uo pipefail

# shellcheck source=../lib.sh
. "$(dirname "$0")/../lib.sh"

# The service runs as root, whose $HOME is /root: name the operator's home.
OPERATOR_HOME="${OPERATOR_HOME:-$HOME}"
COOLDOWN="${COOLDOWN:-300}"

WATCH_TREES=(   # everything below these matters
  /etc/sudoers.d
  /etc/systemd/system
  /etc/cron.d
  /etc/cron.daily
  /etc/cron.hourly
  /var/spool/cron
)
WATCH_FILES=(
  "$OPERATOR_HOME/.ssh/authorized_keys"
  /root/.ssh/authorized_keys
  /etc/passwd
  /etc/shadow
  /etc/group
  /etc/gshadow
  /etc/sudoers
  /etc/crontab
)

declare -A WATCHED=() PARENTS=() LAST_PUSH=()
for f in "${WATCH_FILES[@]}"; do
  WATCHED["$f"]=1
  [[ -d "${f%/*}" ]] && PARENTS["${f%/*}"]=1
done
TREES=()
for p in "${WATCH_TREES[@]}"; do [[ -e "$p" ]] && TREES+=("$p"); done

echo "[start] watching ${#TREES[@]} trees and ${#WATCH_FILES[@]} files through ${#PARENTS[@]} directories" >&2

watch_paths() {
  inotifywait -m -q "$@" --format '%T|%w%f|%e' --timefmt '%H:%M:%S' \
    -e modify,create,delete,move
}

{
  watch_paths -r "${TREES[@]}" & a=$!
  watch_paths "${!PARENTS[@]}" & b=$!
  # If either one dies the whole service must fail, so systemd restarts it.
  wait -n
  echo "[error] an inotifywait process exited" >&2
  kill "$a" "$b" 2>/dev/null
} | while IFS='|' read -r time file event; do
  # The watch on /etc and .ssh sees every file there; pass only the listed ones.
  [[ -v PARENTS["${file%/*}"] && ! -v WATCHED["$file"] ]] && continue
  [[ "$file" =~ (\.sw[px]|~|\.tmp|\.dpkg-(new|old))$ ]] && continue
  [[ "$file" == /var/spool/cron/atjobs/* ]] && continue

  echo "[event] $time $file $event" >&2
  [[ "$file" == /var/spool/cron/* ]] && continue
  [[ "$file" =~ ^/etc/systemd/system/[^/]+\.(wants|requires)/ ]] && continue

  now=$(date +%s)
  (( now - ${LAST_PUSH["$file"]:-0} < COOLDOWN )) && continue
  LAST_PUSH["$file"]=$now
  ntfy_send "File change: ${file##*/}" "Path: $file
Event: $event at $time" high warning,file_folder,eyes &
done
# Reached only when watching has stopped.
exit 1
