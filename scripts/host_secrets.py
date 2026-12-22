"""SSH-derived host identities and enrollment in the shared SOPS file."""

import hashlib
import os
from pathlib import Path
import re
import shlex
import subprocess
import tempfile

from ruamel.yaml import YAML


SHARED_SECRETS = Path("secrets/secrets.yaml")


def run(args, **kwargs):
    return subprocess.run(args, check=True, **kwargs)


def ssh_public_key(identity):
    return run(
        ["ssh-keygen", "-y", "-P", "", "-f", str(identity)],
        capture_output=True,
        text=True,
    ).stdout.strip()


def recipient(identity):
    return run(
        ["ssh-to-age"],
        input=ssh_public_key(identity),
        capture_output=True,
        text=True,
    ).stdout.strip()


def age_identity(identity):
    return run(
        ["ssh-to-age", "-private-key", "-i", str(identity)],
        capture_output=True,
        text=True,
    ).stdout.strip()


def init_identity(root, host, identity):
    """Create/adopt the named key and public record, without accessing SOPS files."""
    if not re.fullmatch(r"[a-z0-9](?:[a-z0-9-]*[a-z0-9])?", host):
        raise ValueError("Invalid hostname")

    directory = root / "dendritic/hosts/nixos" / host

    if not (directory / "default.nix").is_file():
        raise ValueError(f"Host configuration does not exist: {directory}")

    identity = identity.expanduser().resolve()

    if identity.is_relative_to(root.resolve()):
        raise ValueError("Private identities must live outside the repository")

    record = directory / "age-recipient.txt"

    if record.exists() and not identity.exists():
        raise ValueError("Host already has a recipient; restore its identity instead of replacing it")

    if not identity.exists():
        identity.parent.mkdir(parents=True, exist_ok=True, mode=0o700)

        # Publish exclusively so a concurrent invocation cannot replace the key.
        with tempfile.TemporaryDirectory(dir=identity.parent) as temporary:
            generated = Path(temporary) / f"host_{host}_ed25519_key"
            run([
                "ssh-keygen", "-q", "-t", "ed25519", "-N", "",
                "-C", f"host key {host}", "-f", str(generated),
            ])
            os.link(generated, identity)

    identity.chmod(0o600)
    public = recipient(identity)

    if record.exists() and record.read_text().strip() != public:
        raise ValueError("Identity does not match the host's recorded recipient")

    ssh_public = ssh_public_key(identity)
    public_file = Path(str(identity) + ".pub")

    if public_file.exists():
        if public_file.read_text().split()[:2] != ssh_public.split()[:2]:
            raise ValueError("Existing SSH public key does not match the private key")
    else:
        with public_file.open("x") as output:
            output.write(f"{ssh_public} host key {host}\n")
        public_file.chmod(0o644)

    record.write_text(public + "\n")

    return public


def check_recipient(file, public):
    recipients = YAML().load(file)["sops"].get("age", [])

    if not any(entry["recipient"] == public for entry in recipients):
        raise ValueError(f"{file}: host recipient missing; enroll it in the shared secrets first")


def enroll(root, public):
    """Rewrap only the shared file, using the operator's existing SOPS credentials."""
    yaml = YAML()
    config_path = root / ".sops.yaml"
    config = yaml.load(config_path)

    rule = next(
        (
            rule for rule in config["creation_rules"]
            if re.search(rule.get("path_regex", ""), SHARED_SECRETS.as_posix())
        ),
        None,
    )

    if rule is None or len(rule.get("key_groups", [])) != 1:
        raise ValueError("Expected a shared-file SOPS rule with one key group")

    recipients = rule["key_groups"][0].setdefault("age", [])

    if public not in recipients:
        recipients.append(public)
        with config_path.open("w") as output:
            yaml.dump(config, output)

    file = root / SHARED_SECRETS

    run(["sops", "--config", str(config_path), "updatekeys", "--yes", str(file)], cwd=root)
    check_recipient(file, public)


def verify_shared(source, identity, public):
    file = source / SHARED_SECRETS
    check_recipient(file, public)

    env = os.environ.copy()
    env["SOPS_AGE_KEY"] = age_identity(identity)
    env.pop("SOPS_AGE_KEY_FILE", None)
    env.pop("SOPS_AGE_KEY_CMD", None)

    # Never capture plaintext or write it to disk.
    run(["sops", "--decrypt", str(file)], env=env, stdout=subprocess.DEVNULL)


def install_check(source, host, public):
    """Return a remote check script for the already validated frozen source."""
    file = f"/mnt/etc/nixos/{SHARED_SECRETS}"
    checksum = hashlib.sha256((source / SHARED_SECRETS).read_bytes()).hexdigest()
    record = f"/mnt/etc/nixos/dendritic/hosts/nixos/{host}/age-recipient.txt"

    return f"""set -euo pipefail
fail() {{ echo "Install check: $*" >&2; exit 1; }}
findmnt --mountpoint /mnt >/dev/null || fail "/mnt is not a mount point"
key=/mnt/etc/ssh/host_{host}_ed25519_key
test -f "$key" && test ! -L "$key" || fail "Missing identity or identity is a symlink"
test "$(stat -c '%u:%a' "$key")" = 0:600 || fail "Identity must be root-owned with mode 0600"
actual=$(ssh-keygen -y -P "" -f "$key" | ssh-to-age)
test "$actual" = {shlex.quote(public)} || fail "Identity does not match host recipient"
test "$actual" = "$(ssh-to-age -i "$key.pub")" || fail "SSH public/private keys do not match"
test "$(cat {shlex.quote(record)})" = "$actual" || fail "Installed recipient record is missing or stale"
printf '%s\\n' {shlex.quote(checksum + '  ' + file)} | sha256sum --check --status || fail "Installed encrypted file is missing or stale"
SOPS_AGE_KEY=$(ssh-to-age -private-key -i "$key")
export SOPS_AGE_KEY
unset SOPS_AGE_KEY_FILE SOPS_AGE_KEY_CMD
sops --decrypt {shlex.quote(file)} >/dev/null
"""
