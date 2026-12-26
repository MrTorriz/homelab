# Lessons learned

Things that went wrong or nearly did: the cause, and what changed. Newest first. The date is when the problem was found.

| Found | Lesson |
|---|---|
| 2026-12-26 | [The healthcheck that could not see a missing container](#the-healthcheck-that-could-not-see-a-missing-container) |
| 2026-12-20 | [An update that passed every check and served nothing](#an-update-that-passed-every-check-and-served-nothing) |
| 2026-12-18 | [A read-only socket is not read-only](#a-read-only-socket-is-not-read-only) |
| 2026-12-09 | [The outage that silenced its own alarm](#the-outage-that-silenced-its-own-alarm) |
| 2026-12-05 | [A driver that was updated but not loaded](#a-driver-that-was-updated-but-not-loaded) |
| December 2026 | [The image that stopped moving](#the-image-that-stopped-moving) |
| October 2026 | [The tunnel that could not reach its edge](#the-tunnel-that-could-not-reach-its-edge) |
| October 2026 | [A fail-closed guard that closed too late](#a-fail-closed-guard-that-closed-too-late) |
| 2026-09-13 | [Moving a live system without trusting the move](#moving-a-live-system-without-trusting-the-move) |
| 2026-08-29 | [A firewall rule that matched nothing for ten weeks](#a-firewall-rule-that-matched-nothing-for-ten-weeks) |
| 2026-08-29 | [Backups that had never been restored](#backups-that-had-never-been-restored) |
| 2026-07-04 | [One service starved the rest](#one-service-starved-the-rest) |

## The healthcheck that could not see a missing container

**Found:** 2026-12-26, while reviewing the scripts in this repo.

The check for running containers was one line: `docker ps | grep -qw "$name"`. It looks right. But `-w` treats a hyphen as the end of a word, so a running `nextcloud-db` also matched `nextcloud`. The application could be gone and the check would pass, because its database was still up.

It was not the only alarm that could not ring. The same weeks turned up four more:

- **A comparison that crashed.** `count=$(grep -c … || echo 0)` gives two zeros when nothing matches, because `grep -c` prints its own `0` *and* fails. The number test after it was a syntax error exactly when it was needed.
- **A log watcher that understood no lines.** Its pattern did not match the proxy's format: 0 of 400 lines parsed, and it reported a quiet network.
- **The same watcher, again.** Once it could read the lines, every visitor through the tunnel had the tunnel container's internal address, and internal addresses were ignored. It needed the real client address from Cloudflare, trusted only when the request comes from the tunnel.
- **A failed job nobody asked about.** `systemctl --failed` lists the system's units. A timer in the user's own systemd instance failed on almost every run for five days, and nothing looked there.

**What changed:** names are compared exactly, unparsed lines are counted and reported, and the healthcheck asks both systemd instances. More important is the rule: a new check is run against the fault it is supposed to find, before it is trusted. A silent alarm and a healthy system look the same.

## An update that passed every check and served nothing

**Found:** 2026-12-20.

The nightly update job replaced a container, waited, saw it running without restarts, and reported success. The new image had been published without the application in it. The web server inside answered `200 OK` with its default page, and the service had no healthcheck of its own, so there was nothing left to fail. It came to light when a dashboard card showed an error the next day.

**What changed:** the service now has a healthcheck that asks for something only the application can answer, JSON from its own API. With that in place the update job rolls back by itself. *Running* means the process exists, and `200` means that something answered.

## A read-only socket is not read-only

**Found:** 2026-12-18.

cAdvisor was set up like in most guides, with `/`, `/var/run` and `/var/lib/docker` mounted read-only. Those directories contain the Docker socket, the containerd socket and the VPN daemon's control socket. The `:ro` flag protects the *file*: it cannot be deleted or replaced. It does not stop a process from connecting to the socket and sending commands. A compromised metrics exporter could have started a privileged container, or turned off the VPN.

**What changed:** cAdvisor now sees only `/proc` and `/sys`, has no capabilities, and reads Docker through the same proxy as the dashboards. It also needs one call to containerd, so a small nginx container without a network lets exactly that call through and answers `403` to everything else ([nginx.conf](../docker/containerd-proxy/nginx.conf)). The price is per-container disk usage, which nobody looked at.

## The outage that silenced its own alarm

**Found:** 2026-12-09.

The VPN stopped connecting for more than a day. The most likely cause was the dullest one: the prepaid account had run out. Lockdown mode did its job, and nothing left the host outside the tunnel. That included the alarm. Push notifications reach the phone over the internet, so the alert about the dead tunnel had to go through the dead tunnel.

**What changed:** the healthcheck warns 14 days before the account expires, and so does the login banner. The general problem remains: a host cannot report its own isolation. What arrives then is Cloudflare's e-mail about the tunnel, sent from outside.

## A driver that was updated but not loaded

**Found:** 2026-12-05.

An unattended update replaced the NVIDIA driver's files while the old kernel module was still loaded. From then on the two versions disagreed, `nvidia-smi` failed, and any container that restarted would have lost the GPU.

**What changed:** the GPU driver is excluded from unattended updates and updated by hand, followed by a reboot. A weekly job reboots the host only when something needs it, and only if backups, VPN, disks and the driver build are in order first.

## The image that stopped moving

**Found:** December 2026.

Grafana had not been updated for half a year, and no one had noticed, because every update check said it was current. It was: the publisher had stopped releasing under that image name and moved to another. `latest` still pointed at the last build. cAdvisor had done the same thing earlier, with a new registry.

**What changed:** [`image-freshness.py`](../scripts/monitoring/image-freshness.py) asks the opposite question. Besides "is there a newer image?" it alerts when the *newest* image is itself more than 60 days old. An update check that finds nothing has two explanations, and only one of them is good.

## The tunnel that could not reach its edge

**Found:** October 2026.

External access went down while every service worked locally. The tunnel daemon could not reach Cloudflare's edge on its transport port from the VPN exit, neither on the original relay nor on ten others. Exactly where it was blocked was never established.

The easy fix would have been to let `cloudflared` bypass the VPN, which would have put its traffic on the ISP connection. Instead `cloudflared` shares the network namespace of a small WARP client. WARP's transport runs over 443 inside the Mullvad tunnel, and a rule in the sidecar rejects the tunnel port on any other interface. See [`docker/cloudflare-egress/`](../docker/cloudflare-egress/README.md).

**What changed:** besides the sidecar, Cloudflare's tunnel-health e-mail is on, so an outage is reported by something that does not run on the host.

## A fail-closed guard that closed too late

**Found:** October 2026, after a 33-hour outage.

The VPN client has an early-boot unit that blocks all traffic until the daemon is up, and the network stack was set to require it. That is what a leak-proof setup wants. Then an unattended security update restarted the network daemon. The blocking unit was a one-shot that ran again whenever the network daemon started, so it laid its "block everything" rules over the running VPN's firewall. The client still said *Connected* while every connection was refused. Nothing leaked, and nothing worked.

**What changed:** the early-boot block skips itself when the daemon is already running, and the watchdog reconnects a dead tunnel instead of only reporting it. A fail-closed mechanism also has to know when it is too late to close. And *Connected* is a claim, not a test.

## Moving a live system without trusting the move

**Done:** 2026-09-13.

Removing the hypervisor meant writing the VM's disk onto the physical SSD: a one-way operation on the only copy of the system, in a machine with two data disks that must never be touched. So every step had to be provable before the next one:

1. A cold export, verified by a full SHA-256 read-back
2. An earlier full copy fetched back from storage and compared byte for byte
3. A boot in an isolated lab, with service tests
4. Data disks held read-only by the kernel during the whole switch
5. A full read-back of the SSD against the source hash before the first boot

**What it gave:** the same installation on bare metal, verified container by container, without a data disk ever being mounted writable. The old layer is described in [proxmox-homelab](https://github.com/MrTorriz/proxmox-homelab).

## A firewall rule that matched nothing for ten weeks

**Found:** 2026-08-29, during a security review.

Docker publishes ports with its own NAT rules, ahead of UFW, so host rules for them belong in the `DOCKER-USER` chain. The rule there named the network card, and the name came from the bare-metal install. After the move into a VM the card had another name, and the rule matched nothing. Every published port was open to the whole LAN, including admin pages that should only have been reachable through the proxy.

Nothing looked wrong. The rule was in the file, its comment described exactly the right threat, and `ufw status` listed it. The **packet counter** told the truth: `0 pkts` on a rule that should see traffic every minute.

Renaming would not have been enough. The destination is rewritten before the filter chain, so `--dports 80,443` sees the *container's* port and not the published one. The rule now matches the original port with `--ctorigdstport`, and the card gets its name from its MAC address.

**What changed:** firewall reviews read packet counters, not configuration. Tests run from a machine that is *not* on the allowlist, because an admin computer always gets through.

## Backups that had never been restored

**Found:** 2026-08-29.

The backup jobs had been green for months, and nothing had ever been restored. The restore guide pointed at an archive format that was no longer produced and a path that did not exist. The VPN client's state was not backed up at all.

**What changed:** the guide was rewritten from what the jobs actually produce. Restores are tested for real, first one service, then all six databases, and since November 2026 by a job every month. See [restore tests](disaster-recovery.md#restore-tests).

## One service starved the rest

**Found:** 2026-07-04.

A machine-learning job and a transcode overlapped and used up the memory. The host went into swap, and what users saw was not a slow photo app but the tunnel returning errors for every hostname.

**What changed:** hard `mem_limit` on every service that can balloon, a small swap file for short peaks, and a rule that a new heavy service gets its cap on day one. A container that passes its limit is killed and restarted alone.
