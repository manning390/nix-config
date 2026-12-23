import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[2]


class BootstrapISOTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)

        self.key = self.root / "bootstrap"
        subprocess.run(
            ["ssh-keygen", "-q", "-t", "ed25519", "-N", "", "-f", str(self.key)],
            check=True,
        )
        self.public = Path(str(self.key) + ".pub")

        fake_bin = self.root / "bin"
        fake_bin.mkdir()
        nix = fake_bin / "nix"
        nix.write_text(
            '#!/usr/bin/env bash\n'
            'if [[ "$1" == eval ]]; then\n'
            '  printf "%s\\n" "$@" > "$TEST_EVAL_LOG"\n'
            '  if [[ "${TEST_EVAL_EXIT:-0}" != 0 ]]; then exit "$TEST_EVAL_EXIT"; fi\n'
            '  cat "$TEST_KEY_FILE"\n'
            '  exit 0\n'
            'fi\n'
            'printf "%s\\n" "$@" > "$TEST_LOG"\n'
            'source="${2%%#*}"\n'
            'source="${source#path:}"\n'
            'cat "$source/authorized_keys" >> "$TEST_LOG"\n'
        )
        nix.chmod(0o700)

        self.env = {
            **os.environ,
            "PATH": f"{fake_bin}:{os.environ['PATH']}",
            "TEST_LOG": str(self.root / "nix.log"),
            "TEST_KEY_FILE": str(self.public),
            "TEST_EVAL_LOG": str(self.root / "eval.log"),
        }

    def invoke(self, *args):
        return subprocess.run(
            ["bash", str(ROOT / "scripts/build-bootstrap-iso.sh"), *map(str, args)],
            env=self.env, text=True, capture_output=True,
        )

    def test_only_public_material_is_passed_to_iso_build(self):
        result = self.invoke()
        self.assertEqual(result.returncode, 0, result.stderr)

        log = self.root.joinpath("nix.log").read_text()
        self.assertIn(self.public.read_text().strip(), log)
        self.assertIn("path:", log)
        self.assertNotIn("--impure", log)
        self.assertNotIn("PRIVATE KEY", log)

        self.assertEqual(self.root.joinpath("eval.log").read_text().splitlines(), [
            "eval", "--raw", f"{ROOT}#bootstrap.publicKey",
        ])

    def test_private_key_output_is_rejected_before_iso_build(self):
        self.env["TEST_KEY_FILE"] = str(self.key)

        result = self.invoke()
        self.assertNotEqual(result.returncode, 0)
        self.assertFalse(self.root.joinpath("nix.log").exists())

    def test_unavailable_key_output_stops_before_iso_build(self):
        self.env["TEST_EVAL_EXIT"] = "7"

        result = self.invoke()
        self.assertEqual(result.returncode, 7)
        self.assertFalse(self.root.joinpath("nix.log").exists())

    def test_independent_flake_authorizes_only_supplied_public_key(self):
        key = self.public.read_text().strip()
        source = self.root / "iso-source"
        shutil.copytree(ROOT / "bootstrap", source)
        source.joinpath("authorized_keys").write_text(key + "\n")

        result = subprocess.run(
            ["nix", "eval", "--json",
             f"path:{source}#nixosConfigurations.bootstrap.config.users.users.nixos.openssh.authorizedKeys.keys"],
            text=True, capture_output=True, check=True,
        )
        self.assertEqual(json.loads(result.stdout), [key])

    def test_public_key_argument_is_no_longer_accepted(self):
        self.assertNotEqual(self.invoke(self.public).returncode, 0)
        self.assertFalse(self.root.joinpath("nix.log").exists())

    def test_installer_uses_key_only_ssh(self):
        result = subprocess.run(
            ["nix", "eval", "--json",
             f"path:{ROOT}/bootstrap#nixosConfigurations.bootstrap.config.services.openssh.settings",
             "--apply", "s: { inherit (s) PasswordAuthentication KbdInteractiveAuthentication PermitRootLogin; }"],
            text=True, capture_output=True, check=True,
        )

        self.assertEqual(json.loads(result.stdout), {
            "PasswordAuthentication": False,
            "KbdInteractiveAuthentication": False,
            "PermitRootLogin": "no",
        })


if __name__ == "__main__":
    unittest.main()
