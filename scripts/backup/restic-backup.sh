#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────
# restic-backup.sh — nightly encrypted, deduplicated snapshot of everything a
# rebuild needs, kept on a different physical disk from the data. On Sundays
# also the whole system disk.
#
#   (no argument)    nightly run from root's cron
#   --init           create the repository, once
#   --check          verify the structure and re-read 10 % of the data
#   --restore-test   restore the newest dumps and two config files, and compare
#
#   1. Refuse to run unless the repository disk is the expected one and has
#      room: a missing mount must never become a backup on the system disk.
#   2. Dump every database first (dumps.lib.sh); one failed dump aborts the run.
#   3. Snapshot, then apply retention: 7 daily, 4 weekly, 6 monthly.
#   4. Sundays: system disk (8 weekly), prune, and re-read 2 % of the data.
#   5. Touch the success marker only after a run with zero errors. The
#      healthcheck trusts the marker's age, not the log.
#
# RESTIC_PASSWORD_FILE must also exist somewhere other than this host.
# Without the password nobody can read the repository, its owner included.
# Run as root. Requires: restic, docker, sqlite3.
# ─────────────────────────────────────────────────────────────
set -uo pipefail
umask 077
. "$(dirname "$0")/../lib.sh"
. "$(dirname "$0")/dumps.lib.sh"

MODE="${1:-}"
case "$MODE" in
  ''|--init|--check|--restore-test) ;;
  *) echo "Usage: $0 [--init|--check|--restore-test]" >&2; exit 2 ;;
esac
(( EUID == 0 )) || { echo "Run as root" >&2; exit 2; }
single_instance restic_backup

OPERATOR_HOME="${OPERATOR_HOME:-$HOME}"
APPDATA_DIR="${APPDATA_DIR:-$OPERATOR_HOME/docker/appdata}"
COMPOSE_DIR="${COMPOSE_DIR:-$OPERATOR_HOME/docker}"
SCRIPTS_DIR="${SCRIPTS_DIR:-$OPERATOR_HOME/scripts}"
PHOTOS_DIR="${PHOTOS_DIR:-/mnt/storage/immich-photos}"
PHOTOS_MIN_FILES="${PHOTOS_MIN_FILES:-1}"     # fewer files than this = wrong mount
REPO_MOUNT="${REPO_MOUNT:-/mnt/media}"
REPO_UUID="${REPO_UUID:-}"                    # optional: expected filesystem UUID
MIN_FREE_GB="${MIN_FREE_GB:-50}"
DUMP_DIR="${DUMP_DIR:-/var/backups/restic-dumps}"
LOG_DIR="${LOG_DIR:-$HOME/logs}"
MARKER_DIR="${MARKER_DIR:-$LOG_DIR/backup-markers}"
LOG_FILE="$LOG_DIR/restic/restic_$(date +%Y%m%d).log"
export RESTIC_REPOSITORY="${RESTIC_REPOSITORY:-$REPO_MOUNT/restic-homelab}"
export RESTIC_PASSWORD_FILE="${RESTIC_PASSWORD_FILE:-/root/.config/restic/password}"
export RESTIC_CACHE_DIR="${RESTIC_CACHE_DIR:-/var/cache/restic}"
mkdir -p "$LOG_DIR/restic" "$MARKER_DIR"

ERRORS=0
log()  { echo "[$(date -Iseconds)] $*" | tee -a "$LOG_FILE"; }
warn() { log "ERROR: $1"; ERRORS=$((ERRORS + 1)); }
clean_dumps() { [[ -d "$DUMP_DIR" ]] && find "$DUMP_DIR" -maxdepth 1 -type f -delete; }
fail() {
  log "ERROR: $1"
  clean_dumps
  ntfy_send "Restic backup FAILED" "$1. Log: $LOG_FILE" high warning,floppy_disk
  exit 1
}
run() { "$@" 2>&1 | tee -a "$LOG_FILE"; return "${PIPESTATUS[0]}"; }

# ── Gates ──
mountpoint -q "$REPO_MOUNT" || fail "$REPO_MOUNT is not mounted"
[[ -z "$REPO_UUID" || "$(findmnt -n -o UUID --target "$REPO_MOUNT")" == "$REPO_UUID" ]] \
  || fail "$REPO_MOUNT is not the expected disk"
free_gb=$(df --output=avail -B1G "$REPO_MOUNT" | tail -1 | tr -d ' ')
(( free_gb >= MIN_FREE_GB )) || fail "only $free_gb GB free on $REPO_MOUNT (minimum $MIN_FREE_GB)"
[[ -s "$RESTIC_PASSWORD_FILE" ]] || fail "the repository password file is missing"

if [[ "$MODE" == --init ]]; then
  [[ ! -e "$RESTIC_REPOSITORY" ]] || fail "the repository already exists"
  run restic init --repository-version 2 || fail "restic init failed"
  exit 0
fi
[[ -f "$RESTIC_REPOSITORY/config" ]] || fail "no repository at $RESTIC_REPOSITORY; run --init"

if [[ "$MODE" == --check ]]; then
  run restic check --read-data-subset 10% || fail "restic check found errors"
  touch "$MARKER_DIR/.last_successful_restic_check"
  exit 0
fi

if [[ "$MODE" == --restore-test ]]; then
  WORK=$(mktemp -d /var/tmp/restore-test.XXXXXXXX) || fail "could not create a work directory"
  trap 'find "$WORK" -delete' EXIT
  restic dump --tag nightly latest "$DUMP_DIR/MANIFEST" > "$WORK/MANIFEST" 2>>"$LOG_FILE"
  [[ -s "$WORK/MANIFEST" ]] || fail "restore test: the newest snapshot has no dump manifest"
  while IFS= read -r dump; do
    restic dump --tag nightly latest "$DUMP_DIR/$dump" > "$WORK/dump" 2>>"$LOG_FILE"
    case "$dump" in
      *.sql)     [[ "$(tail -c 400 "$WORK/dump")" == *"PostgreSQL database cluster dump complete"* ]] ;;
      *.sqlite3) [[ "$(sqlite3 "$WORK/dump" 'pragma integrity_check;' 2>&1)" == ok ]] ;;
      *)         false ;;
    esac && log "restore test: $dump is complete" || warn "restore test: $dump is damaged"
  done < "$WORK/MANIFEST"
  for file in "$COMPOSE_DIR/compose.yml" "$SCRIPTS_DIR/lib.sh"; do
    if restic dump --tag nightly latest "$file" 2>>"$LOG_FILE" | cmp -s - "$file"; then
      log "restore test: $(basename "$file") matches the live file"
    else
      warn "restore test: $(basename "$file") differs (it may have changed since the snapshot)"
    fi
  done
  (( ERRORS == 0 )) || fail "the restore test failed"
  touch "$MARKER_DIR/.last_successful_restore_test"
  log "Restore test passed"
  exit 0
fi

# ── Nightly run ──
log "Backup started"
install -d -m 700 "$DUMP_DIR"
clean_dumps
STAGE=$(mktemp -d /var/tmp/restic-stage.XXXXXXXX) || fail "could not create the dump staging directory"
trap 'find "$STAGE" -delete 2>/dev/null' EXIT
dump_databases "$STAGE" "$DUMP_DIR" fail 2>&1 | tee -a "$LOG_FILE"
(( PIPESTATUS[0] == 0 )) || exit 1   # fail() has already reported it

SOURCES=("$DUMP_DIR" "$APPDATA_DIR" "$COMPOSE_DIR" "$SCRIPTS_DIR"
         "$OPERATOR_HOME/.ssh" "$OPERATOR_HOME/.config" /etc/mullvad-vpn)
for path in "${SOURCES[@]}"; do
  [[ -e "$path" ]] || fail "source $path is missing"
done
# Photo originals live on the other data disk. Too few files means the disk is
# not there; snapshotting that would age the real photos out of the retention.
photos=$(find "$PHOTOS_DIR" -type f 2>/dev/null | wc -l)
if (( photos >= PHOTOS_MIN_FILES )); then
  SOURCES+=("$PHOTOS_DIR")
else
  warn "photo originals skipped: only $photos files in $PHOTOS_DIR"
fi

# Live databases (the dumps are what gets restored), logs, caches, metrics and
# anything the service rebuilds by itself.
EXCLUDES=(
  '*.db-shm' '*.db-wal' '*.log' "$APPDATA_DIR/**/logs"
  "$APPDATA_DIR/prometheus/data" "$APPDATA_DIR/loki/data" "$APPDATA_DIR/alloy/data"
  "$APPDATA_DIR/uptime-kuma/kuma.db*" "$APPDATA_DIR/tdarr/server/Tdarr/DB2/SQL"
  "$APPDATA_DIR/miniflux-db" "$APPDATA_DIR/nextcloud-db" "$APPDATA_DIR/immich/postgres"
  "$APPDATA_DIR/adguard/work" "$APPDATA_DIR/portainer"
  "$APPDATA_DIR/jellyfin/cache" "$APPDATA_DIR/jellyfin/log"
  "$PHOTOS_DIR/thumbs" "$PHOTOS_DIR/encoded-video"
)
run restic backup --tag nightly "${EXCLUDES[@]/#/--exclude=}" "${SOURCES[@]}"
rc=$?
clean_dumps
case $rc in
  0) ;;
  3) warn "the snapshot is incomplete: some files could not be read" ;;
  *) fail "restic backup failed (exit $rc)" ;;
esac
run restic forget --tag nightly --keep-daily 7 --keep-weekly 4 --keep-monthly 6 \
  || warn "restic forget failed"

if [[ "${RESTIC_WEEKLY:-$(date +%u)}" == 7 ]]; then
  run restic backup --tag system --one-file-system \
    --exclude /dev --exclude /proc --exclude /sys --exclude /run --exclude /tmp \
    --exclude /mnt --exclude /media --exclude /var/tmp --exclude /var/cache --exclude /var/log \
    --exclude /var/lib/docker --exclude /var/lib/containerd --exclude /var/backups \
    --exclude "$APPDATA_DIR" --exclude "$OPERATOR_HOME/.cache" \
    / /boot /boot/efi || warn "the system snapshot is missing or incomplete"
  run restic forget --tag system --keep-weekly 8 || warn "restic forget (system) failed"
  run restic prune --max-unused 5% || warn "restic prune failed"
  if run restic check --read-data-subset 2%; then
    touch "$MARKER_DIR/.last_successful_restic_check"
  else
    warn "restic check found errors"
  fi
fi

find "$LOG_DIR/restic" -maxdepth 1 -name 'restic_*.log' -mtime +30 -delete
if (( ERRORS > 0 )); then
  log "Done with $ERRORS error(s)"
  ntfy_send "Restic backup: $ERRORS error(s)" "See $LOG_FILE" high warning,floppy_disk
  exit 1
fi
touch "$MARKER_DIR/.last_successful_restic"
log "Done without errors"
