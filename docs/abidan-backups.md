# Archive and wiki backup downloads

The `abidan-archive-backup` aspect pulls completed recovery bundles from the Abidan application server.
It is included but disabled on glaciem.
The producer is configured separately in `~/Code/nix/iteration110`; see that repository's `docs/backups.md` for capture contents and restore instructions.

## Configure glaciem

Generate a dedicated SSH key on a trusted machine, store its private key in SOPS, and authorize its public key in the producer's `services.abidan.backups.authorizedKeys`.
Do not reuse an administrator or application deployment key.
Verify the server's SSH host key through an existing trusted connection or console.
Do not trust an unverified `ssh-keyscan` result.

Add the following to glaciem's NixOS configuration, replacing the placeholders:

```nix
sops.secrets.abidan_backup_ssh_key = {
  owner = "root";
  mode = "0400";
};

environment.etc."ssh/abidan-backup-known-hosts".text = ''
  abidanarchive.com ssh-ed25519 REPLACE_WITH_VERIFIED_SERVER_HOST_KEY
'';

local.abidan-archive-backup = {
  enable = true;
  host = "abidanarchive.com";
  identityFile = "/run/secrets/abidan_backup_ssh_key";
  knownHostsFile = "/etc/ssh/abidan-backup-known-hosts";
  storagePath = "/bulk/backups/abidan-archive";
  retain = 30;
  maxAgeHours = 36;
  # failureUnits = ["your-notification.service"];
};
```

For a non-default SSH port, set `port` and use `[hostname]:port` in the known-hosts entry.
The service uses its own SSH settings, not a personal `~/.ssh/config`.
The private key is supplied through a systemd credential.
It authenticates as the restricted `abidan-backup` account by default.
No database password or remote sudo access is required.

## Transfer and retention

An hourly system timer pulls every unseen completed bundle still available on the server.
Downloads use private temporary directories and are published only after size and SHA-256 verification.
Failed transfers are retried from the beginning on the next run.
The destination must have space for the advertised archive plus a 1 GiB reserve.
The puller never extracts remote archives.

The default local retention keeps the latest 30 captured bundles.
Rotation runs only after a successful pull with a sufficiently recent backup.
Server deletions do not delete local copies.
Keep local retention at least as large as server retention to avoid repeatedly downloading locally rotated bundles still offered by the server.
The server's short history limits what can be recovered after glaciem has been offline; it cannot pull backups that no longer exist there.

The default staging path is covered by glaciem's `/bulk` ZFS source in the existing homelab Restic configuration.
Downloads there are root-only but not encrypted at the application layer; Restic encrypts its separate repository.
Check dataset coverage and exclusions if changing the destination.
Restic snapshots retain additional history according to the homelab retention policy.
The compressed bundles may deduplicate less efficiently than uncompressed source files.
Preserve an independent Restic password and consider a further off-site copy.

## Monitoring

Both timers catch up after downtime.
A separate hourly freshness check fails when the newest local capture is older than `maxAgeHours`, even when SSH is unavailable.
Capture time, not download time, determines freshness.
Failed transfers and stale remote backups also fail the pull service without rotating local history.
Configure `failureUnits` or external monitoring; the default empty list only records failures in systemd and the journal.
Monitor free space on both hosts.
The freshness check verifies manifest and file-size consistency, not a full rehash of historical archives.
Restic checks and restore-time SHA-256 verification provide additional integrity checks.

```sh
sudo systemctl start abidan-archive-backup.service
sudo systemctl start abidan-archive-backup-freshness.service
systemctl list-timers 'abidan-archive-backup*'
journalctl -u abidan-archive-backup.service -u abidan-archive-backup-freshness.service
```

A successful oneshot normally returns to inactive.
Check its exit status and journal rather than expecting a continuously running service.
Perform an isolated restore of both applications before relying on the backups.

## Tests

```sh
python3 -B scripts/test-abidan-backups.py
```

The tests use local subprocesses instead of SSH and do not contact the production server.
