#!/usr/bin/env bash
# alerting-demo.sh — sanitised demo of the event-driven security layer.
# Used by docs/img/alerting.gif. Shows the watchers, what is only logged and
# what reaches the phone, in the login banner's layout (sections with a grey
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
mid  $'\U000F0342' 'SSH login'    "$(dot ok) active $(c 90 '· the operator is logged, anyone else is a push')"
mid  $'\U000F000B' 'sudo'         "$(dot ok) active $(c 90 '· the operator is logged, anyone else is a push')"
mid  $'\U000F0DCA' 'Files'        "$(dot ok) active $(c 90 '· SSH keys, sshd, sudoers, cron and units')"
mid  $'\U000F0868' 'Containers'   "$(dot ok) active $(c 90 '· out of memory, or still down after 25 s')"
last $'\U000F0437' 'Proxy logs'   "$(dot ok) active $(c 90 '· path scans and bursts of 4xx, 6 pushes an hour at most')"
printf '\n'

title 'Logged, no push'
mid  $'\U000F0342' 'SSH login'    "today 07:12 $(c 90 '· operator, from the admin workstation')"
mid  $'\U000F000B' 'sudo'         "today 07:14 $(c 90 '· operator, interactive')"
last $'\U000F0868' 'jellyfin'     "today 09:30 $(c 90 '· exited, back after 6 s')"
printf '\n'

title 'Pushed to the phone'
mid  $'\U000F0DCA' 'File watcher' "$(dot bad) yesterday 23:41 $(c 31 'high') $(c 90 '· /etc/ssh/sshd_config modified')"
mid  $'\U000F0437' 'Proxy scan'   "$(dot warn) today 11:03 $(c 33 'high') $(c 90 '· path scan from test-source-a, 41 requests')"
last $'\U000F0868' 'tdarr'        "$(dot warn) today 11:20 $(c 33 'high') $(c 90 '· out of memory, restarted by Docker')"
printf '\n'

sleep 0.5
printf '  %s detection layer live %s\n' "$(dot ok)" "$(c 90 '· 3 logged, 3 pushed in 24 h')"
printf '    %s\n' "$(c 90 'a push means: do something')"
