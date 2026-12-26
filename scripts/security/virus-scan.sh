#!/usr/bin/env bash
# virus-scan.sh — weekly rootkit scan with rkhunter and chkrootkit.
#
# Findings push at once. Warnings only go to the log and the status file, which
# the weekly digest reads: rkhunter warns about every updated package.
# Requires: root, rkhunter and/or chkrootkit, ${LOG_DIR}.
set -uo pipefail
. "$(dirname "$0")/../lib.sh"

LOG_DIR="${LOG_DIR:-$HOME/logs}"
LOG="$LOG_DIR/virus_scan.log"
STATUS_FILE="$LOG_DIR/virus_scan.status"
DATE=$(date '+%Y-%m-%d %H:%M')
mkdir -p "$LOG_DIR"

# Only this run is judged. Searching the accumulated log would let one old
# finding raise the alarm every week from then on.
RK_LOG=$(mktemp) && CK_LOG=$(mktemp) || exit 1
trap 'rm -f -- "$RK_LOG" "$CK_LOG"' EXIT
warnings=0 rootkits=0 infected=0 scanners=0

if command -v rkhunter >/dev/null; then
  rkhunter --check --skip-keypress --quiet --logfile "$RK_LOG" >/dev/null 2>&1
  # grep -c prints 0 and exits 1 on no match, so no "|| echo 0" here.
  warnings=$(grep -cE '^\[[0-9:]+\] Warning:' "$RK_LOG")
  rootkits=$(sed -nE 's/.*Possible rootkits: *([0-9]+).*/\1/p' "$RK_LOG" | tail -1)
  scanners=$((scanners + 1))
fi

if command -v chkrootkit >/dev/null; then
  chkrootkit > "$CK_LOG" 2>&1
  # Case-sensitive on purpose: a clean check prints "not infected", a finding
  # prints "INFECTED". With -i every healthy line counts as an infection.
  infected=$(grep -cE 'INFECTED|Vulnerable' "$CK_LOG")
  scanners=$((scanners + 1))
fi

{
  echo "=== Virus scan $DATE ==="
  cat "$RK_LOG" "$CK_LOG"
} >> "$LOG"

found=$(( ${rootkits:-0} + infected ))
if (( scanners == 0 )); then
  status="$DATE | NOT RUN: neither rkhunter nor chkrootkit is installed"
  ntfy_send "Virus scan did not run" "Neither rkhunter nor chkrootkit is installed." high warning
elif (( found > 0 )); then
  status="$DATE | $found FINDING(S)"
  ntfy_send "Virus scan: $found finding(s)" "Check $LOG now." urgent rotating_light,biohazard
elif (( warnings > 0 )); then
  status="$DATE | $warnings warning(s), 0 findings"
else
  status="$DATE | clean"
fi
echo "$status" | tee -a "$LOG" > "$STATUS_FILE"

log_rotate "$LOG" 2000
