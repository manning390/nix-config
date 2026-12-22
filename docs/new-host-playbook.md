# NixOS host setup runbook

Use this runbook for x86_64 NixOS installations on bare metal or virtual machines.
It does not cover NixOS-WSL or Darwin/macOS, which require separate setup workflows.

**Build the bootstrap ISO → boot the target → install from the configuration machine.**

The configuration machine manages the host configuration, identities, and builds.
The target only needs to boot the ISO and connect to the network.

## Prerequisites

- A Linux configuration machine with this checkout, Nix flakes, and access to private
  inputs including `nix-private`. Run repository commands from the checkout root.
- Existing credentials that can decrypt the shared SOPS secrets.
- An established bootstrap SSH key: its public key for the ISO, and its private key
  available to SSH on the configuration machine.
- An x86_64 target, network access, and USB installation media.

Run `nix develop` on the configuration machine for the installation tools.

## 1. Build the bootstrap ISO

**On the configuration machine:**

```sh
just build-bootstrap-iso
```

The builder uses the configured bootstrap public key from the pinned flake inputs;
no separate private-repository checkout is needed.
The independent bootstrap image authorizes that public login key. It contains no
permanent host private keys or private flake inputs. SSH is key-only; root SSH is disabled.

Write `result-bootstrap/iso/*.iso` to USB using an imaging application, or:

```sh
lsblk
sudo dd if=result-bootstrap/iso/*.iso of=/dev/<usb-device> bs=4M status=progress conv=fsync
```

**Verify the whole USB device first. This overwrites it.**

## 2. Boot the target

Boot the ISO and connect networking. Ethernet uses DHCP; use `nmtui` for Wi-Fi.
At the target's console, note its address and SSH fingerprint:

```sh
ip -brief address
ssh-fingerprints
```

Use a trusted network: the live installer user has passwordless sudo.

## 3. Install from the configuration machine

```sh
just install-host <hostname> <target-ip>
```

Use a bare IPv4 or IPv6 address; the SSH user defaults to `nixos`. Compare the
first-connection fingerprint with the target's console before accepting it.

The installer guides you through:

- **Configuration:** collect hardware, create missing host/Disko configuration and
  a stable host ID, then pause for review. `default.nix` sets `networking.hostId`
  and imports the named `disk-<hostname>` module exported by `disk.nix`.
  Existing files are not overwritten.
- **Identity:** create or restore the permanent SSH/SOPS key, confirm its encrypted
  backup in `nix-private`, and approve enrollment in the shared secrets file.
- **Build and install:** wait for edits and staging of new files, validate/build
  the frozen configuration, then require `ERASE <hostname> <target-ip>` before
  running Disko. Provision the identity, verify decryption, install, and offer to reboot.

Review user/login settings, aspects, disk IDs, boot settings, and persistence.
Validation/build failures return to the review gate without modifying target disks.

**Disko destroys data on the confirmed disks.** The generated default is single-disk
GPT/ext4 with UEFI or BIOS boot support. Edit the layout during review for encryption,
ZFS, RAID, swap, or other storage requirements. Existing hosts must use Disko and
stable disk IDs before proceeding.

Private inputs and secrets are evaluated on the configuration machine. The installed
configuration is a frozen source snapshot at `/etc/nixos`; later checkout edits do
not change that installation. Review and commit the resulting repository changes.

No root password is set during installation. Ensure the configured user has usable
login/sudo credentials before confirming. The installer does not copy its bootstrap
login identity into the target. The installed system's normal SSH policy applies;
the private SSH module may separately provision bootstrap client access for its users.

## Host identity

The permanent SSH/SOPS identity follows the existing naming standard:

```text
/etc/ssh/host_<hostname>_ed25519_key
/etc/ssh/host_<hostname>_ed25519_key.pub
```

Its derived public age recipient is recorded in the host's `age-recipient.txt`.
`networking.hostId` is separate metadata, not the SOPS identity.
Only the shared `secrets/secrets.yaml` is enrolled by this workflow.

Private keys are generated outside the checkout under
`${XDG_STATE_HOME:-$HOME/.local/state}/nix-config/host-identities/<hostname>/`.
Back up the private key encrypted in `nix-private`, recoverable using an existing
configuration/recovery identity. Never commit it in plaintext. With impermanence,
ensure the named installed SSH key persists across reboot.

## Reinstalls and recovery

Append these options to `just install-host <hostname> <target-ip>`:

| Option | Use |
| --- | --- |
| `--identity /secure/path/host_<hostname>_ed25519_key` | Restore/adopt an existing host key, mode `0600`, rather than generate a replacement. |
| `--prepare-only` | Review and build without modifying target disks; local configuration, identities and shared recipients may still change. |
| `--resume` | Continue an interrupted install using the original ISO session, mounted `/mnt`, and frozen configuration. Never reformats. |
| `--restart` | Deliberately begin a new reviewed installation; requires another destructive confirmation. |

Keep the same `--identity` path when resuming. If Disko failed partway or the original
root is no longer mounted, stop and inspect storage manually; automatic resume refuses
to proceed.

When a new ISO session reuses an IP, verify its fingerprint at the console before
updating your `known_hosts`. The installer never bypasses host-key checks or removes
trust records automatically.
