#!/usr/bin/env python3
"""Guided installation from the configuration machine onto the bootstrap ISO."""

import argparse
import ipaddress
import json
import os
from pathlib import Path
import re
import shlex
import shutil
import subprocess
import sys
import tempfile
import time
from urllib.parse import urlencode

import host_secrets


ROOT = Path(__file__).resolve().parent.parent


def run(args, **kwargs):
    return subprocess.run([str(arg) for arg in args], check=True, cwd=ROOT, **kwargs)


def output(args):
    return run(args, capture_output=True, text=True).stdout.strip()


def build(source, host, name, out_link):
    # Capture only the store path; nom's progress stays visible on stderr.
    return run(
        [
            "nom", "build",
            f"{source}#nixosConfigurations.{host}.config.system.build.{name}",
            "--print-out-paths", "--out-link", out_link,
        ],
        stdout=subprocess.PIPE,
        text=True,
    ).stdout.strip()


def fail(message):
    raise ValueError(message)


def confirm(message, expected):
    if input(f"\n{message}\nType {expected!r} to continue: ").strip() != expected:
        fail("Cancelled; no further operations performed")


def destination(target):
    # Bare IP only: no shell fragments, SSH options, usernames or ambiguous DNS.
    return f"nixos@{ipaddress.ip_address(target)}"


def store_uri(target, *, mounted=False):
    address = ipaddress.ip_address(target)
    host = f"[{address}]" if address.version == 6 else str(address)
    parameters = {"remote-program": "/run/current-system/sw/bin/bootstrap-nix-daemon"}

    if mounted:
        parameters["remote-store"] = "local?root=/mnt"

    return f"ssh-ng://nixos@{host}?" + urlencode(parameters)


def ssh_options():
    control = os.environ.get("BOOTSTRAP_SSH_CONTROL_PATH")

    return (
        [
            "-o", "ControlMaster=auto",
            "-o", "ControlPersist=600",
            "-o", f"ControlPath={control}",
        ]
        if control else []
    )


def remote(target, command, *, capture=False, **kwargs):
    result = run(
        ["ssh", *ssh_options(), destination(target), command],
        text=True,
        capture_output=capture,
        **kwargs,
    )

    return result.stdout.strip() if capture else None


def fetch_hardware(host, target):
    path = ROOT / "dendritic/hosts/nixos" / host / "hardware.nix"

    if path.exists():
        return

    with tempfile.NamedTemporaryFile(mode="w") as scan:
        remote(
            target,
            "sudo -n nixos-generate-config --show-hardware-config --root / --no-filesystems",
            stdout=scan,
        )

        if not Path(scan.name).stat().st_size:
            fail("The target returned an empty hardware scan")

        run(["bash", ROOT / "scripts/generate-hardware.sh", host, "--input", scan.name])


def inspect_target(target):
    machine = remote(
        target,
        "test \"$(cat /etc/bootstrap-installer)\" = nix-config-bootstrap-v1"
        " && sudo -n true && cat /etc/machine-id",
        capture=True,
    )

    if not re.fullmatch(r"[0-9a-f]{32}", machine):
        fail("Bootstrap machine-id is missing or invalid")

    return machine


def disk_devices(config):
    devices = [disk["device"] for disk in config["disks"].values()]

    if not devices:
        fail("No Disko disks configured; import a Disko layout before installing")

    if any(not re.fullmatch(r"/dev/disk/by-id/[A-Za-z0-9_.:+-]+", disk) for disk in devices):
        fail("Use stable /dev/disk/by-id/ paths for every Disko disk")

    return sorted(set(devices))


def check_disks(target, devices):
    for device in devices:
        quoted = shlex.quote(device)
        kind = remote(target, f"test -b {quoted} && lsblk -dn -o TYPE {quoted}", capture=True)

        if kind != "disk":
            fail(f"{device} is not a whole disk on the target")

        remote(target, f"lsblk -o NAME,SIZE,MODEL,SERIAL,FSTYPE,MOUNTPOINTS {quoted}")


def disk_module(host, device, firmware="uefi"):
    """Export a named NixOS module, imported explicitly by the host entrypoint."""
    boot = (
        "boot.loader.systemd-boot.enable = true;\n"
        "    boot.loader.efi.canTouchEfiVariables = true;"
        if firmware == "uefi"
        else f"boot.loader.grub = {{ enable = true; device = {json.dumps(device)}; }};"
    )

    boot_partition = (
        '''ESP = {
                size = "1G"; type = "EF00";
                content = { type = "filesystem"; format = "vfat"; mountpoint = "/boot"; };
              };'''
        if firmware == "uefi"
        else 'BIOS = { size = "1M"; type = "EF02"; };'
    )

    return f'''{{inputs, ...}}: {{
  flake.modules.nixos.disk-{host} = {{
    imports = [inputs.disko.nixosModules.disko];
    {boot}
    disko.devices.disk.main = {{
      type = "disk";
      device = {json.dumps(device)};
      content = {{
        type = "gpt";
        partitions = {{
          {boot_partition}
          root = {{
            size = "100%";
            content = {{ type = "filesystem"; format = "ext4"; mountpoint = "/"; }};
          }};
        }};
      }};
    }};
  }};
}}
'''


def write_disk(host, directory, target):
    path = directory / "disk.nix"

    if path.exists():
        fail(
            f"Review {path} and import self.modules.nixos.\"disk-{host}\" in default.nix; "
            "the existing disk module will not be overwritten"
        )

    remote(target, "ls -l /dev/disk/by-id/")
    device = input("Whole target disk (/dev/disk/by-id/...): ").strip()
    disk_devices({"disks": {"main": {"device": device}}})
    check_disks(target, [device])

    firmware = remote(
        target,
        "if test -d /sys/firmware/efi; then echo uefi; else echo bios; fi",
        capture=True,
    )

    with path.open("x") as file:
        file.write(disk_module(host, device, firmware))

    print(f"Created {path.relative_to(ROOT)}; review it and git add it.")
    print(f'Ensure default.nix imports self.modules.nixos."disk-{host}".')


def evaluate(source, host):
    return json.loads(output([
        "nix", "eval", "--json", f"{source}#nixosConfigurations.{host}.config",
        "--apply", """c: {
          hostname = c.networking.hostName;
          hostId = c.networking.hostId;
          system = c.nixpkgs.hostPlatform.system;
          disks = if c ? disko then
            builtins.mapAttrs (_: disk: { inherit (disk) device; }) c.disko.devices.disk
            else {};
          keyPaths = if c ? sops then c.sops.age.sshKeyPaths else [];
        }""",
    ]))


def validate_config(config, host, architecture):
    if config["hostname"] != host:
        fail("Evaluated networking.hostName does not match the requested host")

    if not re.fullmatch(r"[0-9a-fA-F]{8}", config["hostId"]) or config["hostId"] == "00000000":
        fail("Configure a stable, nonzero eight-digit hexadecimal networking.hostId")

    if config["system"] != f"{architecture}-linux":
        fail("Configured architecture does not match the target")

    if f"/etc/ssh/host_{host}_ed25519_key" not in config["keyPaths"]:
        fail("SOPS is not configured to use the named host SSH key")

    return disk_devices(config)


def prepare(args, directory, identity, state_dir):
    if not (directory / "default.nix").exists():
        run(["bash", ROOT / "scripts/generate-host.sh", args.host])
        new = True
    else:
        new = False

    if new:
        write_disk(args.host, directory, args.target_ip)

    fetch_hardware(args.host, args.target_ip)

    public = host_secrets.init_identity(ROOT, args.host, identity)
    print(f"\nHost identity: {identity}\nPublic age recipient: {public}")
    print("Back up the host SSH private key encrypted in nix-private.")
    print("This script never edits private-repository or host-specific SOPS files.")

    confirm(
        "Confirm that a recovery/configuration identity can restore that backup.",
        f"BACKED UP {args.host}",
    )

    confirm(
        "Enroll this recipient in the shared secrets file using your existing SOPS credentials?",
        "UPDATE",
    )
    host_secrets.enroll(ROOT, public)

    architecture = remote(args.target_ip, "uname -m", capture=True)

    while True:
        input(
            f"\nReview/edit {directory.relative_to(ROOT)} (user, aspects, storage, boot and persistence).\n"
            "Review .sops.yaml and secrets/secrets.yaml; git add all intended new files.\n"
            "Press Enter to regenerate the flake, freeze the configuration and build; Ctrl-C cancels: "
        )

        try:
            run(["nix", "run", ".#write-flake"])
            config = evaluate(ROOT, args.host)

            if not config["disks"]:
                write_disk(args.host, directory, args.target_ip)
                continue

            if not config["hostId"]:
                fail(f"Set a stable networking.hostId in {directory / 'default.nix'}")

            snapshot = Path(json.loads(output(["nix", "flake", "metadata", "--json", str(ROOT)]))["path"])
            config = evaluate(snapshot, args.host)
            devices = validate_config(config, args.host, architecture)

            public = (snapshot / directory.relative_to(ROOT) / "age-recipient.txt").read_text().strip()

            if host_secrets.recipient(identity) != public:
                fail("Frozen host recipient does not match the local SSH identity")

            host_secrets.verify_shared(snapshot, identity, public)
            check_disks(args.target_ip, devices)

            # GC roots keep exactly this reviewed source and build alive for recovery.
            run(["nix-store", "--realise", snapshot, "--add-root", state_dir / "source", "--indirect"])

            builds = {}
            for name in ["toplevel", "diskoScript"]:
                builds[name] = build(snapshot, args.host, name, state_dir / name)

            return {
                "snapshot": str(snapshot),
                "devices": devices,
                "public": public,
                "system": builds["toplevel"],
                "disko": builds["diskoScript"],
            }
        except (ValueError, OSError, subprocess.CalledProcessError) as error:
            print(f"\nNot ready: {error}\nFix the configuration and retry; target disks have not been touched.")


def save_state(path, state):
    temporary = path.with_suffix(".new")

    with temporary.open("w") as file:
        json.dump(state, file, indent=2)
        file.write("\n")

    temporary.chmod(0o600)
    temporary.replace(path)


def stage_files(path, snapshot, identity, host):
    path.mkdir(parents=True, exist_ok=True, mode=0o700)
    path.chmod(0o700)

    etc = path / "etc"
    ssh = etc / "ssh"
    ssh.mkdir(parents=True)
    etc.chmod(0o755)
    ssh.chmod(0o755)

    key = ssh / f"host_{host}_ed25519_key"
    shutil.copyfile(identity, key)
    key.chmod(0o600)

    public = Path(str(key) + ".pub")
    public.write_text(host_secrets.ssh_public_key(identity) + "\n")
    public.chmod(0o644)

    # Only the immutable Nix source snapshot, not the checkout's .git/ignored files.
    shutil.copytree(snapshot, etc / "nixos")


def copy_files(target, path):
    with subprocess.Popen(
        ["tar", "-C", str(path), "-cpf", "-", "etc"],
        stdout=subprocess.PIPE,
    ) as archive:
        try:
            remote(
                target,
                "sudo -n tar -C /mnt -xpf - --no-same-owner",
                stdin=archive.stdout,
            )
        finally:
            archive.stdout.close()

        if archive.wait() != 0:
            fail("Failed to stream installation files")


def finish(args, identity, state, state_path, temporary):
    snapshot = Path(state["snapshot"])

    if not snapshot.is_dir() or not Path(state["system"]).exists():
        fail("Frozen source/build is unavailable; recover the recorded GC roots before resuming")

    if host_secrets.recipient(identity) != state["public"]:
        fail("SSH identity does not match this installation session")

    # Refuse accidental key rotation or overwriting an unrelated installation.
    key = f"/mnt/etc/ssh/host_{args.host}_ed25519_key"
    existing = remote(
        args.target_ip,
        f"if sudo -n test -e {key}; then sudo -n ssh-keygen -y -P '' -f {key} | ssh-to-age; fi",
        capture=True,
    )

    if existing and existing != state["public"]:
        fail("Mounted target contains a different SSH/SOPS identity")

    stage = temporary / "files"
    stage_files(stage, snapshot, identity, args.host)

    print("Copying the built system directly into the mounted target store.")
    run([
        "nix", "copy", "--no-check-sigs",
        "--to", store_uri(args.target_ip, mounted=True),
        state["system"],
    ])

    # Preserve an earlier source tree when recovering a partially completed install.
    remote(
        args.target_ip,
        "if sudo -n test -e /mnt/etc/nixos; then "
        f"sudo -n mv /mnt/etc/nixos /mnt/etc/nixos.previous-{time.time_ns()}; fi",
    )
    copy_files(args.target_ip, stage)

    remote(
        args.target_ip,
        "sudo -n bash -s",
        input=host_secrets.install_check(snapshot, args.host, state["public"]),
    )

    state["phase"] = "installing"
    save_state(state_path, state)

    remote(
        args.target_ip,
        "sudo -n nixos-install --no-root-passwd --no-channel-copy "
        f"--system {shlex.quote(state['system'])}",
    )

    state["phase"] = "installed"
    save_state(state_path, state)

    print("\nInstalled and checked. No root password was set; ensure your configured user can log in.")
    if input("Remove the ISO when appropriate. Reboot now? [y/N] ").lower() == "y":
        remote(args.target_ip, "sudo -n systemctl reboot")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("host")
    parser.add_argument("target_ip", help="Bare target IP; SSH user defaults to nixos")
    parser.add_argument(
        "--identity",
        type=Path,
        help="Restore/adopt an existing named SSH private key",
    )

    mode = parser.add_mutually_exclusive_group()
    mode.add_argument(
        "--resume",
        action="store_true",
        help="Continue this session without formatting; /mnt must remain mounted",
    )
    mode.add_argument(
        "--restart",
        action="store_true",
        help="Start a separately confirmed fresh installation",
    )
    parser.add_argument(
        "--prepare-only",
        action="store_true",
        help="Stop after review and local builds, before disk changes",
    )
    args = parser.parse_args()

    if not re.fullmatch(r"[a-z0-9](?:[a-z0-9-]*[a-z0-9])?", args.host):
        fail("Invalid hostname")
    destination(args.target_ip)

    if not sys.stdin.isatty():
        fail("Run interactively: review and destructive confirmations cannot be bypassed")

    directory = ROOT / "dendritic/hosts/nixos" / args.host
    state_base = Path(os.environ.get("XDG_STATE_HOME", Path.home() / ".local/state"))
    state_dir = state_base / "nix-config/host-identities" / args.host
    state_dir.mkdir(parents=True, exist_ok=True, mode=0o700)

    if state_dir.resolve().is_relative_to(ROOT):
        fail("Installer state and private keys must stay outside this repository")

    identity = (args.identity or state_dir / f"host_{args.host}_ed25519_key").expanduser().resolve()
    if identity.is_relative_to(ROOT):
        fail("Private keys must stay outside the repository")

    state_path = state_dir / "install-session.json"
    previous = json.loads(state_path.read_text()) if state_path.exists() else {}

    if previous and args.restart:
        confirm("Abandon the previous session? This does not erase disks yet.", f"RESTART {args.host}")
        state_path.rename(state_dir / f"install-session.previous-{time.time_ns()}.json")
        previous = {}

    if previous and not args.resume:
        fail(f"An installation session exists at {state_path}; use --resume or explicitly --restart")
    if args.resume and not previous:
        fail("No installation session to resume")

    with tempfile.TemporaryDirectory(prefix="bootstrap-") as temp:
        temporary = Path(temp)
        control = str(temporary / "ssh")
        os.environ["BOOTSTRAP_SSH_CONTROL_PATH"] = control
        os.environ["NIX_SSHOPTS"] = shlex.join(ssh_options())

        try:
            print("Verify the target SSH fingerprint against its console; never bypass host-key checks.")
            machine = inspect_target(args.target_ip)
            remote(args.target_ip, "lsblk -o NAME,SIZE,MODEL,SERIAL,FSTYPE,MOUNTPOINTS")

            if previous:
                if previous["target"] != args.target_ip or previous["machine"] != machine:
                    fail("Resume target does not match the original live installer session")

                if not previous.get("rootMount"):
                    fail("Partitioning did not finish; recover/mount storage manually before starting a new reviewed session")

                mount = remote(args.target_ip, "findmnt -n -o SOURCE,FSTYPE,FSROOT --mountpoint /mnt", capture=True)
                if mount != previous["rootMount"]:
                    fail("The original target root is not mounted; automatic repartitioning is forbidden")

                confirm(
                    "Resume using the original frozen configuration, without formatting?",
                    f"RESUME {args.host}",
                )
                finish(args, identity, previous, state_path, temporary)
                return

            state = prepare(args, directory, identity, state_dir)
            if args.prepare_only:
                print("Preparation complete. No target disks were modified.")
                return

            print("\nWILL ERASE these configured disks:\n" + "\n".join(state["devices"]))
            if inspect_target(args.target_ip) != machine:
                fail("The live installer identity changed during preparation")

            check_disks(args.target_ip, state["devices"])
            confirm(
                "All data on these disks will be destroyed.",
                f"ERASE {args.host} {args.target_ip}",
            )

            state.update(target=args.target_ip, machine=machine, phase="partitioning")
            save_state(state_path, state)

            run(["nix", "copy", "--no-check-sigs", "--to", store_uri(args.target_ip), state["disko"]])
            remote(args.target_ip, f"sudo -n {shlex.quote(state['disko'])}")

            state["rootMount"] = remote(
                args.target_ip,
                "findmnt -n -o SOURCE,FSTYPE,FSROOT --mountpoint /mnt",
                capture=True,
            )
            state["phase"] = "partitioned"
            save_state(state_path, state)

            finish(args, identity, state, state_path, temporary)
        finally:
            subprocess.run(
                ["ssh", "-S", control, "-O", "exit", destination(args.target_ip)],
                stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
            )


if __name__ == "__main__":
    try:
        main()
    except (ValueError, OSError, subprocess.CalledProcessError, KeyboardInterrupt, EOFError) as error:
        print(f"\nStopped: {error}", file=sys.stderr)
        print("No destructive phase is retried automatically. See docs/new-host-playbook.md for recovery.", file=sys.stderr)
        sys.exit(1)
