"""Identity tests use disposable fixtures, never the repository's real secrets."""

import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

from ruamel.yaml import YAML

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import host_secrets as bootstrap


class HostSecretsTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.base = Path(self.temp.name)

        self.root = self.base / "repo"
        self.directory = self.root / "dendritic/hosts/nixos/testhost"
        self.directory.mkdir(parents=True)
        self.directory.joinpath("default.nix").write_text("{}\n")

        self.identity = self.base / "state/host_testhost_ed25519_key"
        self.file = self.root / bootstrap.SHARED_SECRETS
        self.file.parent.mkdir()

        self.recovery = self.base / "recovery_ed25519_key"
        subprocess.run(
            ["ssh-keygen", "-q", "-t", "ed25519", "-N", "", "-f", str(self.recovery)],
            check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
        )

        public = bootstrap.recipient(self.recovery)
        self.root.joinpath(".sops.yaml").write_text(
            "keys:\n"
            f"  - &recovery {public}\n"
            "creation_rules:\n"
            "  - path_regex: secrets.yaml$\n"
            "    key_groups:\n"
            "      - age: [*recovery]\n"
        )

        self.addCleanup(patch.stopall)
        patch.dict(os.environ, {
            "SOPS_AGE_KEY": bootstrap.age_identity(self.recovery),
            "SOPS_AGE_KEY_FILE": "/dev/null",
        }).start()

        self.file.write_text("test_value: harmless-fixture\n")
        subprocess.run(
            ["sops", "--config", str(self.root / ".sops.yaml"), "--encrypt", "--in-place", str(self.file)],
            check=True, cwd=self.root,
        )

    def init(self, identity=None):
        return bootstrap.init_identity(self.root, "testhost", identity or self.identity)

    def test_init_is_private_and_repeatable(self):
        public = self.init()
        original = self.identity.read_bytes()

        self.assertEqual(self.identity.stat().st_mode & 0o777, 0o600)
        self.assertEqual(self.init(), public)
        self.assertEqual(self.identity.read_bytes(), original)

        self.assertEqual(self.directory.joinpath("age-recipient.txt").read_text().strip(), public)
        self.assertEqual(
            Path(str(self.identity) + ".pub").read_text().split()[:2],
            bootstrap.ssh_public_key(self.identity).split()[:2],
        )

    def test_init_does_not_access_sops_files(self):
        self.root.joinpath(".sops.yaml").unlink()
        self.file.unlink()

        self.init()

        self.assertTrue(self.identity.is_file())
        self.assertFalse(self.root.joinpath(".sops.yaml").exists())

    def test_refuses_regeneration_and_mismatched_identity(self):
        self.init()

        with self.assertRaisesRegex(ValueError, "restore"):
            self.init(self.base / "missing.txt")

        with self.assertRaisesRegex(ValueError, "does not match"):
            self.init(self.recovery)

    def test_refuses_identity_inside_checkout(self):
        with self.assertRaisesRegex(ValueError, "outside"):
            self.init(self.root / "key.txt")

        self.assertFalse(self.root.joinpath("key.txt").exists())

    def test_shared_enrollment_and_decryption_are_repeatable(self):
        public = self.init()

        with self.assertRaisesRegex(ValueError, "recipient missing"):
            bootstrap.verify_shared(self.root, self.identity, public)

        bootstrap.enroll(self.root, public)
        bootstrap.enroll(self.root, public)
        bootstrap.verify_shared(self.root, self.identity, public)

        data = YAML().load(self.root / ".sops.yaml")
        self.assertEqual(len(data["creation_rules"][0]["key_groups"][0]["age"]), 2)

    def test_enrollment_ignores_unrelated_files(self):
        unrelated = self.root / "secrets/unrelated.yaml"
        unrelated.write_text("untouched fixture\n")

        public = self.init()
        bootstrap.enroll(self.root, public)
        bootstrap.verify_shared(self.root, self.identity, public)

        self.assertEqual(unrelated.read_text(), "untouched fixture\n")

    def test_installed_identity_and_ciphertext_are_checked_without_evaluation(self):
        public = self.init()
        script = bootstrap.install_check(self.root, "testhost", public)

        for expected in [
            "host_testhost_ed25519_key", "age-recipient.txt", "0:600",
            "ssh-to-age -private-key", "sha256sum --check",
            "sops --decrypt /mnt/etc/nixos/secrets/secrets.yaml",
        ]:
            self.assertIn(expected, script)

        for forbidden in ["nix eval", "harmless-fixture", "AGE-SECRET-KEY-", "BEGIN OPENSSH PRIVATE KEY"]:
            self.assertNotIn(forbidden, script)

        subprocess.run(["bash", "-n"], input=script, text=True, check=True)

    def test_invalid_hostname_is_rejected(self):
        with self.assertRaisesRegex(ValueError, "hostname"):
            bootstrap.init_identity(self.root, "../elsewhere", self.identity)


if __name__ == "__main__":
    unittest.main()
