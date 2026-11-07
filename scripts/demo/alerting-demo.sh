#!/usr/bin/env bash
# alerting-demo.sh — sanitised demo of the event-driven security layer.
# Used by docs/img/alerting.gif. Summarises the watchers, fail2ban's sshd jail
# and the ntfy event feed in the login banner's layout (sections with a grey
# stem, Nerd Font icons, one status dot per row). Only prints; never touches
# a real service. All values are illustrative.

set -euo pipefail

c()   { printf '\033[%sm%s\033[0m' "$1" "$2"; }
dot() { case $1 in ok) c 32 '●' ;; warn) c 33 '●' ;; bad) c 31 '●' ;; esac; }

# Same geometry as the banner: icon + label padded to 16 cells, then the value.
title() { printf '  %s%s\n' "$(c 90 '╭─ ')" "$(c '1;37' "$1")"; sleep 0.25; }
row()   {
  local stem=$1 icon=$2 label=$3 value=$4
  printf '  %s%s%*s %s\n' "$(c 90 "$stem ")" "$(c 37 "$icon  $label")" $((13 - ${#label})) '' "$value"
  sleep 0.18
}
mid()  { row '│' "$@"; }
last() { row '╰' "$@"; }

sleep 0.8
printf '\n'
title 'Watchers'
mid  $'\U000F0342' 'SSH login'    "$(dot ok) active $(c 90 '· ssh-login-notify.sh, a push on every login')"
mid  $'\U000F000B' 'sudo'         "$(dot ok) active $(c 90 '· sudo-notify.sh, a push on interactive sudo')"
mid  $'\U000F0437' 'Proxy logs'   "$(dot ok) active $(c 90 '· npm-monitor.service, path scans and 4xx bursts')"
last $'\U000F0DCA' 'Files'        "$(dot ok) active $(c 90 '· file-watcher.service, keys, sudoers, cron, units')"
printf '\n'

title 'fail2ban · sshd'
mid  $'\U000F099D' 'Banned now'   "$(dot ok) 0 $(c 90 '· 14 banned in total')"
mid  $'\U000F0005' 'Failed'       "$(dot ok) 0 now $(c 90 '· 17 in total')"
last $'\U000F0EAE' 'Watching'     "/var/log/auth.log"
printf '\n'

title 'ntfy · homelab-alerts · last 24 h'
mid  $'\U000F1A97' 'File watcher' "$(dot bad) yesterday 23:41 $(c 31 'urgent') $(c 90 '· /etc/ssh/sshd_config modified')"
mid  $'\U000F0342' 'SSH login'    "$(dot ok) today 07:12 $(c 90 'low · login from the admin workstation (LAN)')"
mid  $'\U000F000B' 'sudo'         "$(dot warn) today 07:14 $(c 33 'high') $(c 90 '· interactive sudo on pts/0')"
last $'\U000F0437' 'Proxy scan'   "$(dot warn) today 11:03 $(c 33 'high') $(c 90 '· path scan from test-source-a, 41 requests')"
printf '\n'

sleep 0.5
printf '  %s detection layer live %s\n' "$(dot ok)" "$(c 90 '· 4 events pushed in 24 h · 0 IPs banned right now')"
printf '    %s\n' "$(c 90 'every SSH login and sudo is a push; a push you did not cause is the alarm')"
