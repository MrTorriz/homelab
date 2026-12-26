# Ubuntu hardening checklist

A copy-and-work-through list for any new homelab host. Each item has a one-line "why" — skip nothing without understanding the trade-off.

## Identity & access

- [ ] Create a non-root admin user, add to `sudo` group
- [ ] Disable the root account password: `sudo passwd -l root`
- [ ] Install your SSH public key in `~/.ssh/authorized_keys` and verify login *before* hardening sshd
- [ ] Apply `sshd_config` from this repo, validate with `sshd -t`, reload — **why:** keys-only, no root, strong crypto only
- [ ] Add `AllowUsers <your-user>` and remove any others — **why:** explicit allowlist beats implicit

## Firewall

- [ ] Run `ufw-baseline.sh` — **why:** default-deny is the only sensible default
- [ ] Add LAN admin IPs to the SSH allow-list, not `Anywhere`
- [ ] Verify with `ufw status verbose` that `Default: deny (incoming)` is in effect

## Brute-force protection

- [ ] Install fail2ban, drop in `jail.local` from this repo, restart
- [ ] Verify `fail2ban-client status sshd` shows the jail active
- [ ] If the router has IPS, turn it on in blocking mode — **why:** it sees every device, a host-based IDS sees one

## Patching

- [ ] Enable `unattended-upgrades` for security updates
- [ ] Reboot on a schedule when a kernel needs it, with pre-checks ([`weekly-reboot.sh`](../scripts/maintenance/weekly-reboot.sh)) — **why:** an installed kernel patch protects nothing until it runs
- [ ] Decide per container: automatic update with rollback, or by hand after the release notes
- [ ] Alert on images that stop getting releases — **why:** `latest` can freeze silently

## Container hygiene

- [ ] Every container has `security_opt: [no-new-privileges:true]`
- [ ] No container uses `privileged: true` (document any exception in compose)
- [ ] Containers reach the Docker socket through a proxy (`tecnativa/docker-socket-proxy`), not the raw socket — **why:** `:ro` on a socket does not stop anyone from connecting to it
- [ ] The proxy publishes no port, not even on `127.0.0.1` — **why:** containers with host networking share that loopback
- [ ] No secrets in `command:` — **why:** arguments are visible in the host's process list
- [ ] Secrets live in `.env`, never in compose, never in git
- [ ] Service ports bind to a specific LAN IP, never `0.0.0.0`

## Network

- [ ] Run AdGuard Home (or equivalent) for LAN-wide DNS — **why:** ISP DNS is a leak you can avoid
- [ ] Hand out the host's IP as the only DNS server in DHCP, and block DNS (53/853) to anywhere else at the router
- [ ] Put guests on their own isolated VLAN
- [ ] Turn UPnP off — **why:** otherwise any device can open a port
- [ ] Lockdown-mode VPN on any process that should never leak (torrent, scraping, …)
- [ ] Verify with `vpn-killswitch-check.sh` after every reboot

## External access

- [ ] No port forwarding on the router — confirm with `nmap` from outside
- [ ] If external access is needed, use Cloudflare Tunnel (or equivalent) with OAuth
- [ ] Restrict OAuth to a single identity (your email)
- [ ] TLS certificates from Let's Encrypt with automated renewal

## Monitoring & alerting

- [ ] Disk SMART monitored (Scrutiny or smartd)
- [ ] System metrics visible somewhere (Glances suffices)
- [ ] Push notification path that reaches your phone (ntfy, Pushover, …)
- [ ] A periodic healthcheck that exercises the actual services, not just `systemctl status`
- [ ] Push on change, not on every run — **why:** a channel that repeats itself gets muted

## Backups

- [ ] Nightly snapshot to a different physical disk, databases dumped with their own tools
- [ ] Encrypt the repository and keep its password somewhere other than the host
- [ ] A copy of irreplaceable data outside the house, or a written decision to accept that risk
- [ ] Automated restore test every month — **why:** untested backups are wishful thinking

## Audit

- [ ] Weekly review of UFW logs for unusual sources
- [ ] Weekly review of `fail2ban-client status` for noisy jails
- [ ] Monthly review of running containers vs. expected list
