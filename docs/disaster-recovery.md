# Disaster recovery

What happens if the host dies tonight: what is backed up, how it comes back, which parts have been tested, and which risk is accepted.

## Targets

| Target | Value | Meaning |
|---|---|---|
| **RTO**, time to recover | < 4 hours | From "the host is dead" to "services are up on a replacement" |
| **RPO**, data lost | < 24 hours | Since the last nightly backup |

These are goals for a home server, not promises. New photos and documents usually still exist on the device they came from, so the real loss is often smaller.

## What is backed up

| Copy | Where | When (UTC) | Script |
|---|---|---|---|
| **Snapshot**, encrypted and deduplicated | Media HDD | Daily 02:45 | [`restic-backup.sh`](../scripts/backup/restic-backup.sh) |
| **System disk**, same repository | Media HDD | Sundays | the same |
| **Archive**, plain `tar.gz`, two latest kept | Storage HDD | Daily 04:00 | [`backup-appdata.sh`](../scripts/backup/backup-appdata.sh) |

The live data is on the SSD and the storage disk, and the snapshots are on the third disk. Any single disk can die without taking both the data and its backup with it.

Two formats on purpose. restic gives history, encryption and deduplication, but needs its password and a working restic. The archive can be opened with `tar` on any machine.

**In the backup:** container configuration, consistent dumps of all six databases, photo originals, the files in Nextcloud, Compose and environment files, the VPN client's state, and once a week the system disk itself.

**Not in the backup:** films and series, read-only mirrors of other computers, downloads, transcoder cache, thumbnails that Immich rebuilds, container images, and logs.

**Retention:** 7 daily, 4 weekly and 6 monthly snapshots; 8 weekly copies of the system disk. The whole repository is 35 GB.

### Rules the scripts follow

- **Dump first.** A copy of a running Postgres directory is not a backup. The scripts use `pg_dumpall` and `sqlite3 .backup`, and one failed or empty dump aborts the run.
- **Check the disk before writing.** A missing mount must never turn into a backup on the system disk.
- **Publish by rename.** An archive gets its real name only when it is complete.
- **Mark success, not failure.** A marker is touched only after a run without errors, and the healthcheck alerts on its age. A job that never starts never fails either.
- **Read it back.** `restic check` re-reads part of the data every Sunday, and [`backup-verify.sh`](../scripts/backup/backup-verify.sh) opens the newest archive and every dump inside it.

## The accepted risk

**There is no copy outside the house.** Until November 2026 the backups also went to cloud storage, encrypted. That ended by decision when the subscription did.

| Event | Covered? |
|---|---|
| A deleted file, a broken upgrade, a corrupt database | Yes, by snapshots |
| A dead disk, any one of the three | Yes, by the copy on another disk |
| A dead motherboard or power supply | Yes, the disks move to another machine |
| Ransomware or an attacker with root | Partly: the repository is on the same host and can be destroyed |
| Fire, theft, flood | **No** |

The last two rows are the reason the usual advice is 3-2-1. This setup is not that, and it is written down here so that nobody, including the operator, believes otherwise. A disk that is rotated out of the house would close the gap without a subscription.

## Restore tests

An untested backup is a guess. What has been restored:

| Date | Test | Result |
|---|---|---|
| 2026-08-29 | One service from the backup, started in a throwaway container | Data intact, users and configuration identical, service answered |
| 2026-09-13 | The whole system disk, block by block, from VM to physical SSD | Read back and matched the source hash; every container healthy |
| 2026-10-11 | All six database dumps, loaded into isolated instances | All six restored and read back |
| 2026-11-12 | The weekly copy of the system files | Checksums matched, everything unpacked |
| 2026-12-25 | Dumps and configuration files from restic | Complete, and identical to live |

The restic test now runs by itself on the first Monday of every month, and the healthcheck alerts if it stops succeeding.

Still open: a full rebuild on an empty machine, timed from start to finish.

## Scenario A: one service is broken

The most common case. About ten minutes.

```bash
cd "$COMPOSE_DIR" && docker compose stop "$SERVICE"

restic snapshots --tag nightly                   # pick a snapshot from before the fault
restic restore <snapshot> --target /var/tmp/restore --include "$APPDATA_DIR/$SERVICE"

mv "$APPDATA_DIR/$SERVICE" "$APPDATA_DIR/$SERVICE.broken"
mv "/var/tmp/restore$APPDATA_DIR/$SERVICE" "$APPDATA_DIR/$SERVICE"
docker compose up -d "$SERVICE"
```

A service with a database gets an empty database container and the dump loaded into it, never a copied data directory. Keep the `.broken` directory until the service has proven itself.

## Scenario B: the system disk is gone, the data disks are fine

Two to three hours.

1. Install Ubuntu 26.04 on a new SSD.
2. Identify the data disks by **serial number and filesystem UUID**, never by `sdX`. Mount them. Never format or repartition them.
3. Apply the baseline from this repo: `security/ufw-baseline.sh`, fail2ban, SSH, sysctl.
4. Restore the VPN client's state, bring the tunnel up in lockdown mode and check the exit **before** any download client starts.
5. Restore Compose files, environment files and `${APPDATA_DIR}` from restic.
6. Start the databases empty and load the dumps. Then `docker compose up -d` for the rest.
7. Run `healthcheck.sh` and `vpn-killswitch-check.sh`.

## Scenario C: the whole machine is gone

**The disks survived** (a dead motherboard): move them to another computer and continue from B.

**The disks are gone too:** the configuration in this repo and its private counterpart can rebuild the services in an evening. Photos and documents are lost, except for what is still on phones and computers. This is the risk described above.

## Scenario D: an attacker or ransomware

1. Pull the network cable. Power off. Do not reboot.
2. Boot from rescue media and find out what was touched, and when.
3. Take a copy of the restic repository before anything else.
4. Restore from a snapshot that is older than the intrusion, onto a clean installation.
5. Rotate every secret: tokens, API keys, SSH keys, database passwords.
6. Find the way in before anything goes online again.

## What this depends on

| Secret | Kept | Without it |
|---|---|---|
| restic password | Outside this host | The snapshots cannot be read by anyone |
| VPN account number | Outside this host | No egress at all, since lockdown blocks everything else |
| Cloudflare account | Outside this host | The tunnel cannot be recreated |
| Domain registrar login | Outside this host | Certificates cannot be reissued |

A password manager that runs only on the server it is meant to restore is not a place to keep these.

## Checklist for 03:00

- [ ] Which scenario is it? Change nothing until you know.
- [ ] Is the newest snapshot recent, and older than the fault?
- [ ] Data disks identified by serial number and mounted, not formatted
- [ ] Firewall, SSH and fail2ban in place
- [ ] VPN up in lockdown mode, and `vpn-killswitch-check.sh` passes
- [ ] `${APPDATA_DIR}` restored, and the dumps loaded into empty databases
- [ ] `docker compose up -d`, and every container healthy
- [ ] External access tested from a phone on mobile data
- [ ] What was missing from this page? Write it down now.
