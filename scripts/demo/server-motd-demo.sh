#!/usr/bin/env bash
# server-motd-demo.sh — fixed snapshot of the SSH login banner for the docs GIF,
# exactly as the host printed it on 2026-11-07 with MOTD_DEMO=1 (layout, glyphs,
# palette, values): the demo mode swaps the LAN address, the login source and the
# VPN relay for placeholders. The uptime is the real one at capture, the same
# moment as the Homepage capture. Only prints; never touches the network or the host.

sleep 0.8
printf '%b\n' ''
printf '%b\n' '                                               \033[1;37mmserver\033[0m\033[90m@\033[0m\033[1;37mmserver\033[0m\033[90m  ·  \033[0m\033[37mlan-host\033[0m'
printf '%b\n' ''
printf '%b\n' '                                               \033[90m╭─ \033[0m\033[1;37mSystem\033[0m'
printf '%b\n' '                                               \033[90m│ \033[0m\033[37m󰕈  Ubuntu\033[0m        26.04.1 LTS \033[90mkernel 7.0.0-43-generic\033[0m'
printf '%b\n' '                                               \033[90m│ \033[0m\033[37m󰻠  CPU\033[0m           \033[32m●\033[0m 11 % \033[90mload 0.71 0.98 1.22\033[0m'
printf '%b\n' '   \033[38;5;255m                               ⢀⣀⣀\033[0m          \033[90m│ \033[0m\033[37m󰍛  Memory\033[0m        \033[32m■\033[0m\033[32m■\033[0m\033[32m■\033[0m\033[32m■\033[0m\033[90m■■■■■■\033[0m \033[32m40%\033[0m 6.3 GiB \033[90m/ 15.5 GiB\033[0m'
printf '%b\n' '   \033[38;5;254m                            ⢀⣴⣿⣿⣿⣿⣿⣷⣄\033[0m       \033[90m╰ \033[0m\033[37m󰔟  Uptime\033[0m        21 h 37 min'
printf '%b\n' '   \033[38;5;254m                           ⢠⣿⣿⣿⣿⣿⣿⣿⣿⣿⣇\033[0m'
printf '%b\n' '   \033[38;5;253m                    ⢀⣀⣀⣀⣀  ⠘⣿⣿⣿⣿⣿⣿⣿⣿⣿⡟\033[0m      \033[90m╭─ \033[0m\033[1;37mStorage\033[0m'
printf '%b\n' '   \033[38;5;253m               ⢀⣤⣶⣾⣿⣿⣿⣿⣿⣿⣇  ⠘⠿⣿⣿⣿⣿⣿⡿⠟\033[0m       \033[90m│ \033[0m\033[37m󰋊  root\033[0m          \033[32m■\033[0m\033[32m■\033[0m\033[32m■\033[0m\033[32m■\033[0m\033[32m■\033[0m\033[32m■\033[0m\033[32m■\033[0m\033[90m■■■\033[0m \033[33m73%\033[0m 332 GiB \033[90m/ 461 GiB · 129 GiB free\033[0m\033[90m · 33 °C\033[0m'
printf '%b\n' '   \033[38;5;252m            ⢀⣤⣾⣿⣿⣿⣿⣿⣿⣿⣿⣿⣿⣿⣷⣄⡀  ⠉⠉⠉⠁\033[0m         \033[90m│ \033[0m\033[37m󰆼  store\033[0m         \033[32m■\033[0m\033[32m■\033[0m\033[32m■\033[0m\033[32m■\033[0m\033[32m■\033[0m\033[32m■\033[0m\033[32m■\033[0m\033[33m■\033[0m\033[90m■■\033[0m \033[33m76%\033[0m 2.6 TiB \033[90m/ 3.6 TiB · 866 GiB free\033[0m\033[90m · 30 °C\033[0m'
printf '%b\n' '   \033[38;5;252m           ⣠⣿⣿⣿⣿⣿⣿⡿⠟⠛⠋⠉⠉⠉⠙⠛⠻⢿⣷⣶⣤⣤⣤⣴⣄\033[0m        \033[90m╰ \033[0m\033[37m󰈰  jellyfin\033[0m      \033[32m■\033[0m\033[32m■\033[0m\033[32m■\033[0m\033[32m■\033[0m\033[32m■\033[0m\033[32m■\033[0m\033[32m■\033[0m\033[33m■\033[0m\033[33m■\033[0m\033[90m■\033[0m \033[31m91%\033[0m 3.1 TiB \033[90m/ 3.6 TiB · 322 GiB free\033[0m\033[90m · 30 °C\033[0m'
printf '%b\n' '   \033[38;5;251m   ⢀⣀⣀⡀   ⠸⣿⣿⣿⣿⣿⡿⠋           ⠙⢿⣿⣿⣿⣿⣿⣧\033[0m'
printf '%b\n' '   \033[38;5;250m⢀⣴⣾⣿⣿⣿⣿⣷⣦⡀ ⠈⢿⣿⣿⡏               ⢹⣿⣿⣿⣿⣿⡆\033[0m      \033[90m╭─ \033[0m\033[1;37mNetwork & privacy\033[0m'
printf '%b\n' '   \033[38;5;250m⣾⣿⣿⣿⣿⣿⣿⣿⣿⣷  ⠈⣿⣿                 ⣿⣿⣿⣿⣿⣷\033[0m      \033[90m│ \033[0m\033[37m󰖂  Mullvad\033[0m       \033[32m●\033[0m connected \033[90mWireGuard · exit verified\033[0m'
printf '%b\n' '   \033[38;5;249m⢿⣿⣿⣿⣿⣿⣿⣿⣿⡿  ⢀⣿⣿                 ⣿⣿⣿⣿⣿⡿\033[0m      \033[90m│ \033[0m\033[37m󰦝  Lockdown\033[0m      \033[32m●\033[0m on \033[90mnft DROP\033[0m'
printf '%b\n' '   \033[38;5;249m⠈⠻⢿⣿⣿⣿⣿⡿⠟⠁ ⢀⣾⣿⣿⣇               ⣸⣿⣿⣿⣿⣿⠇\033[0m      \033[90m│ \033[0m\033[37m󱌠  qBittorrent\033[0m   \033[32m●\033[0m bound to wg0-mullvad \033[90mplus Lockdown\033[0m'
printf '%b\n' '   \033[38;5;248m   ⠈⠉⠉⠁   ⢰⣿⣿⣿⣿⣿⣷⣄           ⣠⣾⣿⣿⣿⣿⣿⡟\033[0m       \033[90m│ \033[0m\033[37m󰩠  IPv6\033[0m          \033[32m●\033[0m off \033[90mno default route\033[0m'
printf '%b\n' '   \033[38;5;247m           ⠙⣿⣿⣿⣿⣿⣿⣷⣦⣤⣄⣀⣀⣀⣠⣤⣴⣾⡿⠿⠛⠛⠛⠻⠋\033[0m        \033[90m│ \033[0m\033[37m󱇱  Cloudflare\033[0m    \033[32m●\033[0m tunnel up \033[90m4 connections\033[0m'
printf '%b\n' '   \033[38;5;247m            ⠈⠛⢿⣿⣿⣿⣿⣿⣿⣿⣿⣿⣿⣿⡿⠋⠁  ⣀⣀⣀⡀\033[0m         \033[90m╰ \033[0m\033[37m󰇖  AdGuard\033[0m       \033[32m●\033[0m answering \033[90m33 ms\033[0m'
printf '%b\n' '   \033[38;5;246m               ⠈⠛⠿⢿⣿⣿⣿⣿⣿⣿⡏  ⢠⣶⣿⣿⣿⣿⣿⣷⣦\033[0m'
printf '%b\n' '   \033[38;5;246m                    ⠈⠉⠉⠉⠉  ⢠⣿⣿⣿⣿⣿⣿⣿⣿⣿⣧\033[0m      \033[90m╭─ \033[0m\033[1;37mServices\033[0m'
printf '%b\n' '   \033[38;5;245m                           ⠘⣿⣿⣿⣿⣿⣿⣿⣿⣿⡏\033[0m      \033[90m│ \033[0m\033[37m󰡨  Docker\033[0m        \033[32m●\033[0m 46 of 46 running \033[90m0 unhealthy\033[0m'
printf '%b\n' '   \033[38;5;245m                            ⠈⠻⣿⣿⣿⣿⣿⡿⠋\033[0m       \033[90m│ \033[0m\033[37m󰁯  Backup\033[0m        \033[32m●\033[0m today 05:03'
printf '%b\n' '   \033[38;5;244m                               ⠈⠉⠉\033[0m          \033[90m│ \033[0m\033[37m󰅧  Offsite\033[0m       \033[32m●\033[0m today 06:27 \033[90mGoogle Drive\033[0m'
printf '%b\n' '                                               \033[90m│ \033[0m\033[37m󰚰  Updates\033[0m       \033[32m●\033[0m none \033[90m· no reboot needed\033[0m'
printf '%b\n' '                                               \033[90m╰ \033[0m\033[37m󰍂  Last login\033[0m    today 14:25 \033[90mfrom admin-client\033[0m'
printf '\n\033[90m~\033[0m \033[34m❯\033[0m '
