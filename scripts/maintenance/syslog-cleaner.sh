#!/usr/bin/env bash
# syslog-cleaner.sh — Cap and rotate system logs that grow unbounded.
# Vacuums the systemd journal above 2 GB. Everything else that logs here rotates
# itself: Docker's json-file driver (10 MB x 3 per container), Loki (30 days),
# the restic job (30 days) and the scripts through log_rotate.
# Requires: ${LOG_DIR} (for its own log).
set -uo pipefail
. "$(dirname "$0")/../lib.sh"

LOG_DIR="${LOG_DIR:-$HOME/logs}"
LOG_FILE="${LOG_DIR}/syslog_cleaner.log"
JOURNAL_LIMIT_MB="${JOURNAL_LIMIT_MB:-2048}"
TIMESTAMP=$(date '+%Y-%m-%d %H:%M')
ALERTS=()

mkdir -p "$LOG_DIR"

{
  echo "─── [$TIMESTAMP] syslog_cleaner started ───"

  JOURNAL_MB=$(du -sm /var/log/journal 2>/dev/null | awk '{print $1}')
  JOURNAL_MB=${JOURNAL_MB:-0}
  if [[ $JOURNAL_MB -gt $JOURNAL_LIMIT_MB ]]; then
    journalctl --vacuum-size=1G 2>&1
    echo "[$TIMESTAMP] OK Journal vacuumed: was ${JOURNAL_MB}MB → max 1GB"
    ALERTS+=("Journal pruned: ${JOURNAL_MB}MB → max 1GB")
  else
    echo "[$TIMESTAMP] OK Journal OK (${JOURNAL_MB}MB)"
  fi

  echo "[$TIMESTAMP] Done"
} >> "$LOG_FILE" 2>&1

if [[ ${#ALERTS[@]} -gt 0 ]]; then
  MSG=$(printf '%s\n' "${ALERTS[@]}")
  ntfy_send "Log cleanup" "$MSG" "default" "broom"
fi

log_rotate "$LOG_FILE" 200
