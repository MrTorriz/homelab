#!/usr/bin/env bash
# vpn-killswitch-demo.sh — sanitised demo for VPN kill-switch verification.
# Used by docs/img/vpn-killswitch.gif. Plays the manual test from
# security/vpn-killswitch.md in the login banner's layout:
#
#   check      the checks vpn-killswitch-check.sh runs, plus the firewall
#              policies and DNS path, with the tunnel up
#   down       the same checks after `mullvad disconnect`: nothing gets out
#   reconnect  the tunnel comes back with a Mullvad exit
#
# The tape picks the mode through VPN_STATE. Only prints; no network access.
# Values are illustrative.

set -euo pipefail

VPN_IP="203.0.113.42"   # RFC 5737 documentation prefix
mode=${1:-check}
[[ $mode == check && ${VPN_STATE:-up} == down ]] && mode=down

c()   { printf '\033[%sm%s\033[0m' "$1" "$2"; }
dot() { case $1 in ok) c 32 '●' ;; warn) c 33 '●' ;; bad) c 31 '●' ;; esac; }

# Same geometry as the banner: icon + label padded to 16 cells, then the value.
title() { printf '  %s%s\n' "$(c 90 '╭─ ')" "$(c '1;37' "$1")"; sleep 0.2; }
row()   {
  local stem=$1 icon=$2 label=$3 value=$4
  printf '  %s%s%*s %s\n' "$(c 90 "$stem ")" "$(c 37 "$icon  $label")" $((13 - ${#label})) '' "$value"
  sleep 0.3
}
mid()  { row '│' "$@"; }
last() { row '╰' "$@"; }

LOCK=$'\U000F099D' TUNNEL=$'\U000F0582' FIRE=$'\U000F0483' HOST=$'\U000F048B'
QBIT=$'\U000F1320' BIND=$'\U000F0200' IPV6=$'\U000F0A60' DNS=$'\U000F01D6'

case $mode in
check)
  sleep 0.6
  printf '\n'
  title 'Kill switch'
  mid  "$TUNNEL" 'Tunnel'      "$(dot ok) up $(c 90 '· WireGuard on wg0-mullvad')"
  mid  "$LOCK"   'Lockdown'    "$(dot ok) on $(c 90 '· block traffic when the VPN is disconnected')"
  last "$FIRE"   'Firewall'    "$(dot ok) drop $(c 90 '· nftables input, output and forward policies')"
  printf '\n'
  title 'Egress · as seen from outside'
  mid  "$HOST"   'Host'        "$(dot ok) $VPN_IP $(c 90 '· mullvad_exit_ip true')"
  last "$QBIT"   'qBittorrent' "$(dot ok) $VPN_IP $(c 90 '· mullvad_exit_ip true, asked from inside its container')"
  printf '\n'
  title 'Paths around the tunnel'
  mid  "$BIND"   'Binding'     "$(dot ok) wg0-mullvad $(c 90 '· qBittorrent pinned to the WireGuard interface')"
  mid  "$IPV6"   'IPv6'        "$(dot ok) 0 routes $(c 90 '· nothing can leave beside the tunnel')"
  last "$DNS"    'DNS'         "$(dot ok) through the tunnel $(c 90 '· the ISP resolver is never used')"
  printf '\n'
  sleep 0.4
  printf '  %s host and qbittorrent both exit via Mullvad\n' "$(dot ok)"
  ;;
down)
  sleep 0.6
  printf '\n'
  title 'Kill switch'
  mid  "$TUNNEL" 'Tunnel'      "$(dot bad) down $(c 90 '· mullvad disconnect')"
  mid  "$LOCK"   'Lockdown'    "$(dot ok) on $(c 90 '· still blocking')"
  last "$FIRE"   'Firewall'    "$(dot ok) drop $(c 90 '· nothing falls back to the ISP route')"
  printf '\n'
  title 'Egress · as seen from outside'
  sleep 1.2
  mid  "$HOST"   'Host'        "$(dot ok) no answer $(c 90 '· curl timed out after 5 s')"
  sleep 0.6
  last "$QBIT"   'qBittorrent' "$(dot ok) no answer $(c 90 '· wget timed out after 5 s')"
  printf '\n'
  sleep 0.4
  printf '  %s tunnel down, nothing got out %s\n' "$(dot warn)" "$(c 90 '· an outage, not a leak (exit 4)')"
  ;;
reconnect)
  sleep 0.8
  printf '  %s tunnel up again %s\n' "$(dot ok)" "$(c 90 "· host and qbittorrent exit via $VPN_IP")"
  ;;
esac
