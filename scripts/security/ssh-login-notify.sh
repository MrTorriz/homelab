#!/usr/bin/env bash
# ssh-login-notify.sh — Invoked by pam_exec.so on SSH session open.
# Reads PAM env (PAM_USER, PAM_RHOST, PAM_TYPE, PAM_SERVICE).
#
# The operator's own logins from the LAN are only logged. Automation opens a
# session per command, and at more than 1,300 pushes a day nobody reads the one
# that matters. Pushed instead: any other user from the LAN (high), a source on
# the Docker or VPN networks (default) and an external address (urgent).
set -uo pipefail

[ "${PAM_TYPE:-}" = "open_session" ] || exit 0
[ "${PAM_SERVICE:-}" = "sshd" ] || exit 0

# shellcheck source=../lib.sh
. "$(dirname "$0")/../lib.sh"

USER="${PAM_USER:-?}"
HOST="${PAM_RHOST:-?}"
TIME=$(date '+%H:%M:%S')

OPERATOR="${OPERATOR:-admin}"
LAN_PREFIX="${LAN_PREFIX:-192.0.2.}"       # your LAN, e.g. the first three octets

if [[ "$USER" == "$OPERATOR" && "$HOST" == "$LAN_PREFIX"* ]]; then
  logger -t ssh-login "routine login: $USER from $HOST"
  exit 0
fi

case "$HOST" in
  "$LAN_PREFIX"*)
    PRIORITY="high"; TAG="warning,key"; LOC="LAN"
    ;;
  10.*|172.1[6-9].*|172.2[0-9].*|172.3[01].*)
    PRIORITY="default"; TAG="key"; LOC="Docker/VPN"
    ;;
  *)
    PRIORITY="urgent"; TAG="warning,unlock,rotating_light"; LOC="EXTERNAL"
    ;;
esac

ntfy_send "SSH: $USER@$LOC" "From: $HOST  at $TIME" "$PRIORITY" "$TAG" &
exit 0
