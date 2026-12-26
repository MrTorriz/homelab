# Runbook

Procedures for the incidents that actually happen. Written so a tired version of myself at 03:00 can follow them without thinking.

Each playbook has the same shape:

1. **Detect** — how you know it's happening
2. **Contain** — stop the bleeding first, diagnose second
3. **Diagnose** — find the cause
4. **Recover** — return to a known-good state
5. **Postmortem** — what to write down so this doesn't bite twice

---

## 1. Container keeps restarting

**Symptom:** ntfy push from `healthcheck.sh`, or a card turns red on Homepage, or `docker ps` shows `Restarting (N)`.

### Detect

```bash
docker ps --format 'table {{.Names}}\t{{.Status}}' | grep -i restart
```

### Contain

If the container is spamming logs or hammering a downstream service:

```bash
docker stop <name>          # does not remove, state preserved
```

### Diagnose

```bash
docker logs --tail 200 <name>
docker inspect <name> --format '{{.State.ExitCode}} {{.State.Error}}'
journalctl -u docker --since "10 minutes ago" | grep <name>
```

Common causes, in order of frequency:

| Cause | Signal |
|---|---|
| Config typo after a compose edit | Error appears instantly on start |
| Upstream dep not ready (e.g. Postgres) | `connection refused` in logs |
| Out of disk on appdata volume | `ENOSPC`, `no space left` |
| A new image broke it | Worked yesterday, fails today. Compare `docker image inspect` with `rollback/<name>:previous` |

### Recover

```bash
cd "$COMPOSE_DIR"
docker compose up -d <name>       # re-apply current compose
docker compose restart <name>     # or force a clean restart
```

If an update broke it, the previous image is still on the host. `update-stable-services.sh` rolls back by itself when its own check fails; when a fault shows up later, do it by hand:

```bash
docker tag rollback/<name>:previous <image>:<tag>     # the tag used in compose
docker compose up -d --no-deps --pull never <name>
```

### Postmortem

Did the healthcheck see it? If the container was *running* while the service was broken, give it a healthcheck that asks for something only the application can answer ([why](lessons-learned.md#an-update-that-passed-every-check-and-served-nothing)).

---

## 2. VPN down or misbehaving

**Symptom:** the healthcheck or `vpn-killswitch-check.sh` reports *no answer* or *exit is NOT Mullvad*; downloads stall; external access may also be down because the tunnel sidecar shares the same egress.

> **Lockdown mode is designed so this can't leak** — when the tunnel is down, nothing leaves the host at all. This runbook is the "verify it actually held, then get traffic flowing again" path. *No answer* is an outage; *wrong answer* is a leak and a P0.

### Detect

```bash
mullvad status
./scripts/vpn-killswitch-check.sh; echo "exit $?"   # 2 = wrong exit (leak), 4 = no answer (outage)
```

Do not trust `mullvad status` alone — the client can report *Connected* while its firewall refuses every connection ([lessons learned](lessons-learned.md#a-fail-closed-guard-that-closed-too-late)).

### Contain

Only needed if the check reports a wrong exit:

```bash
docker stop qbittorrent       # traffic stops immediately, torrents pause
```

### Diagnose

```bash
mullvad lockdown-mode get                    # must be on
mullvad relay get                            # location constraint in use
curl -s https://am.i.mullvad.net/json        # does anything get out at all?
sudo nft list ruleset | grep -A1 -E 'chain (input|output|forward)'
journalctl -u mullvad-daemon --since -1h | tail -50
```

If the tunnel won't pass traffic:

- Check the account first: `mullvad account get`. An expired account looks exactly like a network fault, and [it has happened](lessons-learned.md#the-outage-that-silenced-its-own-alarm)
- Check whether a package update just restarted networking — the early-boot block can re-apply itself over a running tunnel
- Check if UDP to the relay is blocked (rare, but happens — switch the tunnel to TCP/443 obfuscation)

### Recover

```bash
mullvad reconnect
./scripts/vpn-killswitch-check.sh && echo "safe"
docker start qbittorrent      # only after the check passes
```

`scripts/vpn-watchdog.sh` does the reconnect on its own every 15 minutes, with a cooldown so a provider-side outage does not become a restart loop.

### Postmortem

If the check ever reported a wrong exit: inspect the nftables counters, audit which processes had outbound non-tunnel traffic during the window, and add a regression check before restarting torrents.

---

## 3. Disk filling up

**Symptom:** `healthcheck.sh` alerts at less than 10 % free on `/` and less than 5 % on the data disks. Usually it is `${MEDIA_DIR}`, because Sonarr and Radarr happily fill it.

### Detect

```bash
df -h | awk 'NR==1 || $5+0 > 80'
du -shx ${MEDIA_DIR}/* | sort -h | tail -20
```

### Contain

Freeze acquisitions — don't add more until you know what you're keeping:

```bash
docker pause sonarr radarr lidarr prowlarr
```

### Diagnose

Three likely causes:

1. **Legitimate growth** — big series pulled recently. Check Sonarr's History tab.
2. **Tdarr queue backed up** — transcoder cache eating space. `du -sh ${STORAGE_DIR}/tdarr-cache`.
3. **Orphaned downloads** — qBittorrent completed but nothing picked them up. Check `qbittorrent` completed tab.

### Recover

For legitimate growth: delete or archive.
For Tdarr cache: it's safe to wipe, Tdarr rebuilds.
For orphans: re-trigger the import in Sonarr/Radarr, or delete and re-grab.

```bash
docker unpause sonarr radarr lidarr prowlarr
```

### Postmortem

If this happens more than once a quarter, the real fix is either bigger disks or a retention policy (Sonarr supports "delete after N days watched via Jellyfin"). Runbooks don't replace capacity planning.

---

## 4. DNS stops resolving on the LAN

**Symptom:** Everything "feels slow," browsers show "server not found," but the router's own web UI works. Classic sign that AdGuard is down.

### Detect

```bash
dig @"$DNS_SERVER" example.com +short   # from a LAN client
docker logs --tail 50 adguardhome
```

### Contain

Do **not** point the LAN at a public resolver. The gateway blocks it, and if it did not, every lookup would go to the ISP's side of the VPN. The host resolves through the VPN and keeps working, so the fix happens there. If one computer must get online meanwhile, use its own VPN client.

### Diagnose

Most common causes:

- **Port 53 collision** — another service (`systemd-resolved`, etc.) bound to :53. `sudo ss -tulpn | grep :53`
- **AdGuard config corruption** — `AdGuardHome.yaml` invalid after an edit. Logs say which line.
- **Upstream dead** — AdGuard is up, but all its upstream resolvers are unreachable.

### Recover

```bash
docker restart adguardhome
dig @"$DNS_SERVER" example.com +short
```

Clients recover by themselves as soon as AdGuard answers.

### Postmortem

If a configuration change caused it, restore `AdGuardHome.yaml` from last night's snapshot instead of repairing it by hand. A second DNS server would also cover this, but only if it filters the same way ([why there is no fallback](network.md#dns)).

---

## 5. External access broken (Cloudflare Tunnel down)

**Symptom:** Services work on LAN but `https://app.example.com` from outside returns Cloudflare error pages.

### Detect

Cloudflare's tunnel-health e-mail usually arrives first. Then:

```bash
docker logs --tail 50 cloudflared
docker inspect -f '{{.State.Health.Status}}' cloudflare-egress
curl -I https://app.example.com   # from phone data, not LAN
```

### Contain

Nothing to contain — this is "external access degraded," not a security event. Internal use is unaffected.

### Diagnose

| Symptom | Cause |
|---|---|
| Cloudflared logs "unauthorized" | Tunnel token rotated or revoked |
| Cloudflared logs "no healthy origin" | NPM is down, not the tunnel |
| The login redirects in a loop | Cloudflare Access policy was edited |
| 521 Web Server Down | Tunnel up, but upstream (NPM) isn't reachable from cloudflared's network |
| Cloudflared can't reach the edge, everything local works | The egress sidecar is unhealthy, or the VPN is down — check section 2 first |

### Recover

Restart in order of blast radius. `cloudflared` lives in the egress sidecar's network namespace, so the sidecar goes first:

```bash
docker restart cloudflare-egress && docker restart cloudflared
docker restart npm            # only if logs point here
```

If the sidecar container was *recreated* (new image), recreate both together: `docker compose up -d --force-recreate cloudflare-egress cloudflared`.

If the tunnel token is revoked, regenerate in the Cloudflare dashboard and update `.env` — do not commit the token.

### Postmortem

Record the symptom → cause mapping in this table if you hit a new failure mode.

---

## General rules

- **Don't fix what you don't understand** — `docker restart` is a reasonable first move, but if it keeps breaking, restart is a coping mechanism, not a fix.
- **Preserve evidence** — container logs survive in Loki for 30 days even after the container is gone. State does not, so copy the data directory before you wipe it.
- **One change at a time** — during an incident, never edit compose, restart AdGuard and reconnect the VPN simultaneously. You'll never know which fix worked.
- **Write down what you learned** — if you used a command not in this runbook, it belongs in this runbook.
