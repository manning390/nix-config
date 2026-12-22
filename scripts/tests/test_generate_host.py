import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
import unittest


SCRIPTS = Path(__file__).resolve().parents[1]


class GenerateHostTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)

        scripts = self.root / "scripts"
        scripts.mkdir()
        shutil.copyfile(SCRIPTS / "generate-host.sh", scripts / "generate-host.sh")
        shutil.copytree(SCRIPTS / "templates", scripts / "templates")

        fake_bin = self.root / "bin"
        fake_bin.mkdir()

        for name in ["nix", "git"]:
            command = fake_bin / name
            command.write_text("#!/usr/bin/env bash\nexit 0\n")
            command.chmod(0o700)

        self.env = {**os.environ, "PATH": f"{fake_bin}:{os.environ['PATH']}"}

    def invoke(self, *args):
        return subprocess.run(
            ["bash", str(self.root / "scripts/generate-host.sh"), *args],
            env=self.env, cwd=self.root, text=True, capture_output=True,
        )

    def test_nixos_host_has_explicit_host_id_and_named_disk_import(self):
        result = self.invoke("testhost")
        self.assertEqual(result.returncode, 0, result.stderr)

        path = self.root / "dendritic/hosts/nixos/testhost/default.nix"
        contents = path.read_text()

        self.assertRegex(contents, r'networking\.hostId = "[0-9a-f]{8}";')
        self.assertIn('self.modules.nixos."disk-testhost"', contents)
        self.assertIn("hardware._.hosts testhost", contents)
        self.assertNotIn("PLACEHOLDER", contents)

        subprocess.run(
            ["nix-instantiate", "--parse", str(path)], check=True, stdout=subprocess.DEVNULL,
        )

        self.assertNotEqual(self.invoke("testhost").returncode, 0)
        self.assertEqual(path.read_text(), contents)

    def test_wsl_host_does_not_import_disk_or_assign_host_id(self):
        result = self.invoke("testwsl", "--type", "wsl")
        self.assertEqual(result.returncode, 0, result.stderr)

        contents = self.root.joinpath("dendritic/hosts/wsl/testwsl/default.nix").read_text()

        self.assertNotIn("networking.hostId", contents)
        self.assertNotIn("disk-testwsl", contents)
        self.assertNotIn("PLACEHOLDER", contents)
        self.assertIsNone(re.search(r"\(hardware\b", contents))

    def test_invalid_hostname_is_rejected(self):
        self.assertNotEqual(self.invoke("../outside").returncode, 0)
        self.assertFalse(self.root.joinpath("dendritic").exists())


if __name__ == "__main__":
    unittest.main()
