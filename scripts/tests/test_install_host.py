import contextlib
import importlib.util
import io
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch
from urllib.parse import parse_qs, urlparse

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

SPEC = importlib.util.spec_from_file_location(
    "install_host", Path(__file__).resolve().parents[1] / "install-host.py"
)
installer = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(installer)


class InstallerTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)

        self.addCleanup(patch.stopall)
        patch.dict(os.environ, {"XDG_STATE_HOME": str(self.root / "state")}).start()
        patch.object(installer, "ROOT", self.root / "repo").start()

        installer.ROOT.mkdir()

    def config(self):
        return {
            "hostname": "testhost",
            "hostId": "1234abcd",
            "system": "x86_64-linux",
            "keyPaths": ["/etc/ssh/host_testhost_ed25519_key"],
            "disks": {"main": {"device": "/dev/disk/by-id/fixture-disk"}},
        }

    def test_default_user_and_ipv6_store(self):
        self.assertEqual(installer.destination("192.0.2.1"), "nixos@192.0.2.1")

        uri = urlparse(installer.store_uri("2001:db8::1", mounted=True))
        self.assertEqual(uri.username, "nixos")
        self.assertEqual(uri.hostname, "2001:db8::1")

        query = parse_qs(uri.query)
        self.assertEqual(query["remote-store"], ["local?root=/mnt"])
        self.assertEqual(query["remote-program"], ["/run/current-system/sw/bin/bootstrap-nix-daemon"])

        for invalid in ["root@192.0.2.1", "-oProxyCommand=bad", "192.0.2.1;reboot"]:
            with self.assertRaises(ValueError):
                installer.destination(invalid)

    def test_validate_config_fails_closed(self):
        config = self.config()
        self.assertEqual(
            installer.validate_config(config, "testhost", "x86_64"),
            ["/dev/disk/by-id/fixture-disk"],
        )

        for key, value in [
            ("hostId", ""), ("hostname", "different"), ("keyPaths", []),
            ("system", "aarch64-linux"), ("disks", {}),
            ("disks", {"main": {"device": "/dev/sda"}}),
        ]:
            with self.subTest(key=key), self.assertRaises(ValueError):
                installer.validate_config({**config, key: value}, "testhost", "x86_64")

    def test_hardware_scan_uses_shared_ssh_and_omits_filesystems(self):
        def scan(target, command, **kwargs):
            kwargs["stdout"].write("{ ... }: {}\n")
            kwargs["stdout"].flush()

        with (
            patch.object(installer, "remote", side_effect=scan) as remote,
            patch.object(installer, "run") as run,
        ):
            installer.fetch_hardware("testhost", "192.0.2.1")

        self.assertIn("--root / --no-filesystems", remote.call_args.args[1])
        self.assertIn("--input", run.call_args.args[0])

    def test_hardware_scan_preserves_existing_file(self):
        path = installer.ROOT / "dendritic/hosts/nixos/testhost/hardware.nix"
        path.parent.mkdir(parents=True)
        path.write_text("existing\n")

        with (
            patch.object(installer, "remote") as remote,
            patch.object(installer, "run") as run,
        ):
            installer.fetch_hardware("testhost", "192.0.2.1")

        remote.assert_not_called()
        run.assert_not_called()
        self.assertEqual(path.read_text(), "existing\n")

    def test_empty_hardware_scan_is_rejected(self):
        with patch.object(installer, "remote"), patch.object(installer, "run") as run:
            with self.assertRaisesRegex(ValueError, "empty hardware"):
                installer.fetch_hardware("testhost", "192.0.2.1")

        run.assert_not_called()

    def test_remote_defaults_to_nixos_and_uses_control_connection(self):
        with patch.dict(os.environ, {"BOOTSTRAP_SSH_CONTROL_PATH": "/fixture/control"}):
            with patch.object(installer, "run") as run:
                installer.remote("192.0.2.1", "true")

        command = run.call_args.args[0]
        self.assertIn("nixos@192.0.2.1", command)
        self.assertIn("ControlPath=/fixture/control", command)

    def test_generated_uefi_and_bios_modules_parse(self):
        for firmware in ["uefi", "bios"]:
            module = installer.disk_module(
                "testhost", "/dev/disk/by-id/fixture-disk", firmware,
            )
            self.assertIn("flake.modules.nixos.disk-testhost", module)
            self.assertIn("inputs.disko.nixosModules.disko", module)
            self.assertNotIn("networking.hostId", module)
            self.assertNotIn("flake.aspects", module)

            subprocess.run(
                ["nix-instantiate", "--parse", "--expr", module],
                check=True, stdout=subprocess.DEVNULL,
            )

    def test_disk_module_is_not_overwritten(self):
        directory = installer.ROOT / "dendritic/hosts/nixos/testhost"
        directory.mkdir(parents=True)
        path = directory / "disk.nix"
        path.write_text("existing\n")
        with (
            patch.object(installer, "remote") as remote,
            self.assertRaisesRegex(ValueError, "will not be overwritten"),
        ):
            installer.write_disk("testhost", directory, "192.0.2.1")

        remote.assert_not_called()
        self.assertEqual(path.read_text(), "existing\n")

    def test_evaluate_ignores_disko_internal_function_metadata(self):
        source = self.root / "flake"
        source.mkdir()
        source.joinpath("flake.nix").write_text('''{
          outputs = {...}: {
            nixosConfigurations.testhost.config = {
              networking = { hostName = "testhost"; hostId = "1234abcd"; };
              nixpkgs.hostPlatform.system = "x86_64-linux";
              sops.age.sshKeyPaths = ["/etc/ssh/host_testhost_ed25519_key"];
              disko.devices.disk.main = {
                device = "/dev/disk/by-id/fixture-disk";
                _packages = pkgs: [];
              };
            };
          };
        }''')

        self.assertEqual(installer.evaluate(source, "testhost"), self.config())

    def test_confirmation_requires_exact_phrase(self):
        with patch("builtins.input", return_value="yes"), self.assertRaises(ValueError):
            installer.confirm("Destroy?", "ERASE testhost 192.0.2.1")

    def test_build_monitors_stderr_without_capturing_it(self):
        result = subprocess.CompletedProcess([], 0, stdout="/nix/store/fixture-system\n")

        with patch.object(installer, "run", return_value=result) as run:
            path = installer.build("/nix/store/source", "testhost", "toplevel", self.root / "result")

        self.assertEqual(path, "/nix/store/fixture-system")
        self.assertEqual(run.call_args.args[0][:2], ["nom", "build"])
        self.assertEqual(run.call_args.kwargs["stdout"], subprocess.PIPE)
        self.assertNotIn("capture_output", run.call_args.kwargs)
        self.assertNotIn("stderr", run.call_args.kwargs)

    def test_build_failure_propagates(self):
        error = subprocess.CalledProcessError(42, ["nom", "build"])

        with patch.object(installer, "run", side_effect=error):
            with self.assertRaises(subprocess.CalledProcessError):
                installer.build("/nix/store/source", "testhost", "toplevel", self.root / "result")

    def test_state_is_private_and_replaceable(self):
        path = self.root / "session.json"
        installer.save_state(path, {"phase": "partitioning"})
        installer.save_state(path, {"phase": "partitioned"})

        self.assertEqual(json.loads(path.read_text()), {"phase": "partitioned"})
        self.assertEqual(path.stat().st_mode & 0o777, 0o600)

    def test_staging_keeps_private_key_outside_frozen_source(self):
        source = self.root / "source"
        source.mkdir()
        source.joinpath("flake.nix").write_text("{}\n")

        key = self.root / "host_testhost_ed25519_key"
        subprocess.run(
            ["ssh-keygen", "-q", "-t", "ed25519", "-N", "", "-f", str(key)],
            check=True,
        )
        stage = self.root / "stage"
        installer.stage_files(stage, source, key, "testhost")

        private = stage / "etc/ssh/host_testhost_ed25519_key"
        self.assertEqual(private.stat().st_mode & 0o777, 0o600)
        self.assertTrue(private.read_text().startswith("-----BEGIN OPENSSH PRIVATE KEY-----"))
        self.assertEqual(list(source.iterdir()), [source / "flake.nix"])
        self.assertEqual(list(stage.joinpath("etc/nixos").iterdir()), [stage / "etc/nixos/flake.nix"])

    def test_prepare_only_cannot_partition_or_install(self):
        args = ["install-host.py", "testhost", "192.0.2.1", "--prepare-only"]

        with (
            patch("sys.argv", args),
            patch("sys.stdin.isatty", return_value=True),
            patch.object(installer, "inspect_target", return_value="fixture-machine"),
            patch.object(installer, "remote"),
            patch.object(installer, "prepare", return_value={}),
            patch.object(installer, "run") as run,
            patch.object(installer, "finish") as finish,
            patch.object(installer.subprocess, "run"),
            contextlib.redirect_stdout(io.StringIO()),
        ):
            installer.main()

        run.assert_not_called()
        finish.assert_not_called()

    def test_cancelled_erase_does_not_touch_target(self):
        args = ["install-host.py", "testhost", "192.0.2.1"]

        with (
            patch("sys.argv", args),
            patch("sys.stdin.isatty", return_value=True),
            patch("builtins.input", return_value="no"),
            patch.object(installer, "inspect_target", return_value="fixture-machine"),
            patch.object(installer, "remote"),
            patch.object(installer, "check_disks"),
            patch.object(installer, "prepare", return_value={"devices": ["/dev/disk/by-id/fixture"]}),
            patch.object(installer, "run") as run,
            patch.object(installer, "finish") as finish,
            patch.object(installer.subprocess, "run"),
            contextlib.redirect_stdout(io.StringIO()),
            self.assertRaises(ValueError),
        ):
            installer.main()

        run.assert_not_called()
        finish.assert_not_called()
        self.assertFalse(list(self.root.rglob("install-session.json")))

    def test_resume_requires_original_mount_without_reformatting(self):
        path = self.root / "state/nix-config/host-identities/testhost/install-session.json"
        path.parent.mkdir(parents=True)
        installer.save_state(path, {
            "target": "192.0.2.1", "machine": "fixture-machine", "phase": "partitioned",
            "rootMount": "/dev/original ext4 /",
        })

        with (
            patch("sys.argv", ["install-host.py", "testhost", "192.0.2.1", "--resume"]),
            patch("sys.stdin.isatty", return_value=True),
            patch.object(installer, "inspect_target", return_value="fixture-machine"),
            patch.object(installer, "remote", return_value="/dev/different ext4 /"),
            patch.object(installer, "run") as run,
            patch.object(installer, "finish") as finish,
            patch.object(installer.subprocess, "run"),
            contextlib.redirect_stdout(io.StringIO()),
            self.assertRaisesRegex(ValueError, "original target root"),
        ):
            installer.main()

        run.assert_not_called()
        finish.assert_not_called()


if __name__ == "__main__":
    unittest.main()
