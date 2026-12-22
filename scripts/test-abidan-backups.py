"""Run with python3 scripts/test-abidan-backups.py; transfers use a fake SSH."""

import datetime
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch


script = Path(__file__).resolve().parents[1] / "dendritic/features/abidan-archive-backup/pull.py"
spec = importlib.util.spec_from_file_location("pull", script)
pull = importlib.util.module_from_spec(spec)
spec.loader.exec_module(pull)


class PullBackups(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.addCleanup(self.temporary.cleanup)

        self.root = Path(self.temporary.name)
        self.store = self.root / "store"
        self.store.mkdir()

        self.payload = b"recovery archive"
        now = datetime.datetime.now(datetime.timezone.utc)
        self.manifest = {
            "version": 1,
            "id": now.strftime("%Y%m%dT%H%M%SZ-") + "1234abcd",
            "created_at": now.isoformat(),
            "size": len(self.payload),
            "sha256": hashlib.sha256(self.payload).hexdigest(),
        }
        self.cfg = {
            "host": "example.org",
            "port": 22,
            "user": "abidan-backup",
            "knownHostsFile": "/test/known_hosts",
            "retain": 2,
            "maxAgeHours": 36,
        }

        credentials = patch.dict(os.environ, {"CREDENTIALS_DIRECTORY": "/run/credentials/test"})
        credentials.start()
        self.addCleanup(credentials.stop)

    def transfer(self, manifest=None):
        # Exercise the real pipe handling without any network access.
        command = ["python3", "-c", f"import sys; sys.stdout.buffer.write({self.payload!r})"]

        with patch.object(pull, "ssh_command", return_value=command):
            pull.download(self.cfg, self.store, manifest or self.manifest)

    def test_verified_atomic_download(self):
        self.transfer()
        backups = pull.completed(self.store)

        self.assertEqual(len(backups), 1)
        self.assertEqual(backups[0][0], self.manifest)
        self.assertFalse(list(self.store.glob(".partial-*")))
        pull.check_freshness(backups, 36)

    def test_checksum_size_and_truncation_fail_without_publication(self):
        for changes in ({"sha256": "0" * 64}, {"size": 1}, {"size": 1000}):
            with self.subTest(changes=changes), self.assertRaises(ValueError):
                self.transfer(self.manifest | changes)

            self.assertEqual(list(self.store.iterdir()), [])

    def test_failed_ssh_does_not_publish(self):
        with patch.object(pull, "ssh_command", return_value=["false"]):
            with self.assertRaises(RuntimeError):
                pull.download(self.cfg, self.store, self.manifest)

        self.assertEqual(list(self.store.iterdir()), [])

    def test_rejects_path_traversal_and_future_timestamp(self):
        for changes in (
            {"id": "../../secret"}, {"sha256": "not-a-hash"}, {"size": -1},
            {"created_at": "2999-01-01T00:00:00+00:00"},
            {"created_at": "2020-01-01T00:00:00"},
        ):
            with self.subTest(changes=changes), self.assertRaises(ValueError):
                pull.validate(self.manifest | changes)

    def test_stale_or_absent_backups_fail(self):
        with self.assertRaises(ValueError):
            pull.check_freshness([], 36)

        old = self.manifest | {"created_at": "2020-01-01T00:00:00+00:00"}
        with self.assertRaises(ValueError):
            pull.check_freshness([(old, None)], 36)

    def test_pulls_all_unseen_and_keeps_copies_missing_from_server(self):
        self.transfer()

        remote = self.manifest | {"id": self.manifest["id"][:-8] + "abcdef12"}
        response = subprocess.CompletedProcess([], 0, stdout=json.dumps([remote]))

        # Mock only the listing; retain the real streaming download.
        real_download = pull.download

        def download(cfg, root, manifest):
            command = ["python3", "-c", f"import sys; sys.stdout.buffer.write({self.payload!r})"]

            with patch.object(pull, "ssh_command", return_value=command):
                real_download(cfg, root, manifest)

        with (
            patch.object(pull.subprocess, "run", return_value=response),
            patch.object(pull, "download", side_effect=download),
        ):
            pull.pull(self.cfg, self.store)

        self.assertEqual(len(pull.completed(self.store)), 2)

    def test_failed_transfer_does_not_prune(self):
        self.transfer()

        remote = self.manifest | {"id": self.manifest["id"][:-8] + "abcdef12"}
        response = subprocess.CompletedProcess([], 0, stdout=json.dumps([remote]))
        with (
            patch.object(pull.subprocess, "run", return_value=response),
            patch.object(pull, "download", side_effect=RuntimeError("interrupted")),
        ):
            with self.assertRaises(RuntimeError):
                pull.pull(self.cfg | {"retain": 1}, self.store)

        self.assertEqual(len(pull.completed(self.store)), 1)

    def test_success_rotates_oldest_but_ignores_unrelated_paths(self):
        self.transfer()

        for day in (1, 2):
            created = datetime.datetime.now(datetime.timezone.utc) - datetime.timedelta(days=day)
            self.transfer(self.manifest | {
                "id": created.strftime("%Y%m%dT%H%M%SZ-") + "abcdef12",
                "created_at": created.isoformat(),
            })

        unrelated = self.store / "keep-me"
        unrelated.mkdir()

        response = subprocess.CompletedProcess([], 0, stdout=json.dumps([self.manifest]))
        with patch.object(pull.subprocess, "run", return_value=response):
            pull.pull(self.cfg, self.store)

        self.assertEqual(len(pull.completed(self.store)), 2)
        self.assertTrue(unrelated.is_dir())
        self.assertTrue((self.store / self.manifest["id"]).is_dir())

    def test_stale_remote_does_not_rotate_local_history(self):
        self.transfer()

        stale = self.manifest | {
            "id": "20200101T000000Z-abcdef12",
            "created_at": "2020-01-01T00:00:00+00:00",
        }
        self.transfer(stale)

        response = subprocess.CompletedProcess([], 0, stdout=json.dumps([stale]))
        with patch.object(pull.subprocess, "run", return_value=response):
            with self.assertRaises(ValueError):
                pull.pull(self.cfg | {"retain": 1}, self.store)

        self.assertEqual(len(pull.completed(self.store)), 2)

    def test_ssh_pins_host_key_and_dedicated_identity(self):
        with patch.dict(os.environ, {"CREDENTIALS_DIRECTORY": "/run/credentials/test"}):
            command = pull.ssh_command(self.cfg, "list")

        self.assertIn("StrictHostKeyChecking=yes", command)
        self.assertIn("UserKnownHostsFile=/test/known_hosts", command)
        self.assertIn("/run/credentials/test/ssh-key", command)
        self.assertEqual(command[-1], "list")


if __name__ == "__main__":
    unittest.main()
