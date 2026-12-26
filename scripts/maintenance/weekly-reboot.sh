#!/usr/bin/env bash
# weekly-reboot.sh — reboot on Sunday, but only when something needs it and
# nothing is in the way. Run as root by ../systemd/weekly-reboot.timer.
#
# Needed = /run/reboot-required exists, or a newer kernel is installed than the
# one running. A blocked reboot sends a push and waits for next Sunday. After a
# reboot, the next healthcheck reports anything that did not come back.
#
# --check prints the decision: no reboot, no push, no log.
set -uo pipefail
. "$(dirname "$0")/../lib.sh"

LOG_DIR="${LOG_DIR:-$HOME/logs}"
LOG_FILE="$LOG_DIR/weekly_reboot.log"
BACKUP_DIR="${BACKUP_DIR:-/mnt/storage/backups}"
BACKUP_LOCK="${BACKUP_LOCK:-/run/lock/backup_pipeline.lock}"
REQUIRED_MOUNTS="${REQUIRED_MOUNTS:-/mnt/storage /mnt/media}"

CHECK_ONLY=false
case "${1:-}" in
  --check) CHECK_ONLY=true ;;
  "") mkdir -p "$LOG_DIR" ;;
  *) echo "Usage: $0 [--check]" >&2; exit 2 ;;
esac
log() { if $CHECK_ONLY; then echo "$1"; else echo "[$(date -Iseconds)] $1" >>"$LOG_FILE"; fi; }

running=$(uname -r)
target=$(basename "$(readlink -f /boot/vmlinuz)")
target=${target#vmlinuz-}
reason=""
[[ -f /run/reboot-required ]] && reason="packages require it"
[[ -n "$target" && "$target" != "$running" ]] && reason="${reason:+$reason, }new kernel $target"
if [[ -z "$reason" ]]; then
  log "No reboot needed (kernel $running)"
  exit 0
fi

BLOCK=()
# Held until the reboot, so no backup can start in between.
if [[ -e "$BACKUP_LOCK" ]]; then
  exec 8<"$BACKUP_LOCK"
  flock -n 8 || BLOCK+=("a backup is running")
fi
pgrep -x restic >/dev/null && BLOCK+=("restic is running")
[[ -n "$(find "$BACKUP_DIR" -maxdepth 1 -name 'appdata_backup_*.tar.gz' -mmin -1560 2>/dev/null)" ]] \
  || BLOCK+=("no appdata archive in the last 26 h")
# Lock files, not process names: unattended-upgrades always has a process running.
fuser -s /var/lib/dpkg/lock-frontend /var/lib/dpkg/lock /var/lib/apt/lists/lock 2>/dev/null \
  && BLOCK+=("a package installation is running")
[[ -z "$(dpkg --audit 2>&1)" ]] || BLOCK+=("dpkg has half-configured packages")
pgrep -f qemu-system >/dev/null && BLOCK+=("lab virtual machines are running")

# The new kernel must be bootable and have its GPU driver built.
[[ -s "/boot/vmlinuz-$target" && -s "/boot/initrd.img-$target" ]] || BLOCK+=("kernel files for $target are missing")
[[ "$(dkms status -k "$target" 2>/dev/null)" == *nvidia*installed* ]] || BLOCK+=("no GPU driver built for $target")

for mount in $REQUIRED_MOUNTS; do
  mountpoint -q "$mount" || BLOCK+=("$mount is not mounted")
done
# Without these the host could send clear-text traffic while it starts.
[[ "$(mullvad lockdown-mode get 2>/dev/null)" == *": on"* ]] || BLOCK+=("VPN lockdown is off")
[[ "$(systemctl is-enabled mullvad-early-boot-blocking.service 2>/dev/null)" == enabled ]] \
  || BLOCK+=("the VPN's early-boot block is not enabled")

if (( ${#BLOCK[@]} )); then
  why=$(printf '%s; ' "${BLOCK[@]}"); why=${why%; }
  log "Needed ($reason) but skipped: $why"
  $CHECK_ONLY || ntfy_send "Reboot skipped" "Needed: $reason
Blocked by: $why
Next attempt on Sunday." high warning
  exit 1
fi
if $CHECK_ONLY; then
  echo "Would reboot: $reason"
  exit 0
fi

log "Rebooting: $reason (from $running)"
log_rotate "$LOG_FILE" 200
ntfy_send "Rebooting" "$reason" low computer
sync
systemctl reboot
