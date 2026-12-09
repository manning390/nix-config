"""Pull immutable recovery bundles over a restricted SSH protocol."""

import datetime
import fcntl
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile


BACKUP_ID = re.compile(r"\d{8}T\d{6}Z-[0-9a-f]{8}")


def validate(manifest):
    if (
        manifest.get("version") != 1
        or not isinstance(manifest.get("id"), str)
        or not BACKUP_ID.fullmatch(manifest["id"])
        or not isinstance(manifest.get("size"), int)
        or manifest["size"] <= 0
        or not isinstance(manifest.get("sha256"), str)
        or not re.fullmatch(r"[0-9a-f]{64}", manifest["sha256"])
    ):
        raise ValueError("Invalid backup manifest")
    created = datetime.datetime.fromisoformat(manifest["created_at"])
    if created.tzinfo is None:
        raise ValueError("Backup timestamp must include a timezone")
    if created > datetime.datetime.now(datetime.timezone.utc) + datetime.timedelta(minutes=5):
        raise ValueError("Backup timestamp is in the future")
    return created


def completed(root):
    found = []
    for path in root.iterdir():
        if BACKUP_ID.fullmatch(path.name) and path.is_dir() and not path.is_symlink():
            manifest = json.loads((path / "manifest.json").read_text())
            validate(manifest)
            if manifest["id"] != path.name:
                raise ValueError(f"Mismatched backup ID: {path}")
            archive = path / "backup.tar.zst"
            if archive.is_symlink() or archive.stat().st_size != manifest["size"]:
                raise ValueError(f"Missing or truncated backup: {path}")
            found.append((manifest, path))
    return sorted(found, key=lambda item: validate(item[0]))


def check_freshness(backups, max_age):
    if not backups:
        raise ValueError("No completed local backups")
    newest = max(validate(manifest) for manifest, _ in backups)
    age = datetime.datetime.now(datetime.timezone.utc) - newest
    if age > datetime.timedelta(hours=max_age):
        raise ValueError(f"Latest backup is stale: {age}")


def ssh_command(cfg, *command):
    return [
        "ssh", "-F", "/dev/null",
        "-o", "BatchMode=yes",
        "-o", "StrictHostKeyChecking=yes",
        "-o", f"UserKnownHostsFile={cfg['knownHostsFile']}",
        "-o", "GlobalKnownHostsFile=/dev/null",
        "-o", "IdentitiesOnly=yes",
        "-o", "ConnectTimeout=30",
        "-o", "ServerAliveInterval=30",
        "-o", "ServerAliveCountMax=3",
        "-i", str(Path(os.environ["CREDENTIALS_DIRECTORY"]) / "ssh-key"),
        "-p", str(cfg["port"]),
        "-l", cfg["user"], cfg["host"], *command,
    ]


def sync_directory(path):
    descriptor = os.open(path, os.O_RDONLY | os.O_DIRECTORY)
    try:
        os.fsync(descriptor)
    finally:
        os.close(descriptor)


def download(cfg, root, manifest):
    stage = Path(tempfile.mkdtemp(prefix=".partial-", dir=root))
    try:
        archive = stage / "backup.tar.zst"
        checksum = hashlib.sha256()
        size = 0
        # A streaming size bound prevents an incorrect server manifest filling
        # the destination disk beyond the advertised payload.
        with subprocess.Popen(
            ssh_command(cfg, "fetch", manifest["id"]), stdout=subprocess.PIPE
        ) as transfer:
            try:
                with archive.open("wb") as output:
                    while block := transfer.stdout.read(1024 * 1024):
                        size += len(block)
                        if size > manifest["size"]:
                            raise ValueError("Transfer exceeds advertised size")
                        output.write(block)
                        checksum.update(block)
                    output.flush()
                    os.fsync(output.fileno())
                if transfer.wait() != 0:
                    raise RuntimeError(f"SSH transfer failed: {manifest['id']}")
            except BaseException:
                transfer.kill()
                transfer.wait()
                raise
        if size != manifest["size"] or checksum.hexdigest() != manifest["sha256"]:
            raise ValueError(f"Backup integrity check failed: {manifest['id']}")
        with (stage / "manifest.json").open("w") as output:
            output.write(json.dumps(manifest, indent=2) + "\n")
            output.flush()
            os.fsync(output.fileno())
        sync_directory(stage)
        stage.rename(root / manifest["id"])
        sync_directory(root)
        print(f"Verified {manifest['id']}", flush=True)
    finally:
        if stage.exists():
            shutil.rmtree(stage)


def pull(cfg, root):
    for path in root.glob(".partial-*"):
        if path.is_dir() and not path.is_symlink():
            shutil.rmtree(path)
    response = subprocess.run(
        ssh_command(cfg, "list"), check=True, capture_output=True, text=True, timeout=120
    )
    manifests = json.loads(response.stdout)
    if not isinstance(manifests, list):
        raise ValueError("Expected a list of backup manifests")
    seen = set()
    local = {manifest["id"]: manifest for manifest, _ in completed(root)}
    for manifest in sorted(manifests, key=validate):
        backup_id = manifest["id"]
        if backup_id in seen:
            raise ValueError("Duplicate remote backup ID")
        seen.add(backup_id)
        if backup_id in local:
            if manifest != local[backup_id]:
                raise ValueError(f"Previously downloaded backup changed: {backup_id}")
            continue
        if shutil.disk_usage(root).free < manifest["size"] + 1024 ** 3:
            raise RuntimeError("Insufficient disk space (including 1 GiB reserve)")
        download(cfg, root, manifest)
    if not manifests:
        raise ValueError("The server has no completed backups")
    # Do not rotate anything on a failed transfer or stale producer.
    check_freshness([(manifest, None) for manifest in manifests], cfg["maxAgeHours"])
    backups = completed(root)
    check_freshness(backups, cfg["maxAgeHours"])
    for _, path in backups[:-cfg["retain"]]:
        shutil.rmtree(path)


def main():
    cfg = json.loads(Path(sys.argv[1]).read_text())
    root = Path(cfg["storagePath"])
    # Both the pull and freshness check share the same lock.
    lock_path = Path("/var/lib/abidan-backup-pull/lock")
    with lock_path.open("w") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        if sys.argv[2] == "pull":
            pull(cfg, root)
        elif sys.argv[2] == "check":
            check_freshness(completed(root), cfg["maxAgeHours"])
        else:
            raise ValueError("Expected pull or check")


if __name__ == "__main__":
    main()
