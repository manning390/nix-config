#!/usr/bin/env bash
set -euo pipefail

if [[ $# -ne 0 ]]; then
    echo "Usage: $0" >&2
    exit 2
fi

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source="$(mktemp -d -t nixos-bootstrap.XXXXXX)"

cleanup() {
    rm -f -- "$source/flake.nix" "$source/flake.lock" "$source/configuration.nix" "$source/authorized_keys"
    rmdir -- "$source"
}

trap cleanup EXIT

nix eval --raw "$root#bootstrap.publicKey" > "$source/authorized_keys"
key="$source/authorized_keys"

ssh-keygen -lf "$key" >/dev/null

if [[ "$(grep -cve '^[[:space:]]*$' "$key")" != 1 ]] ||
    ! grep -Eq '^(ssh-ed25519|ssh-rsa|ecdsa-sha2-[^ ]+) ' "$key"; then
    echo "Expected one OpenSSH public key from bootstrap.publicKey" >&2
    exit 1
fi

cp "$root/bootstrap/flake.nix" "$root/bootstrap/flake.lock" "$root/bootstrap/configuration.nix" "$source/"

nix build \
    "path:$source#nixosConfigurations.bootstrap.config.system.build.isoImage" \
    --out-link "$root/result-bootstrap"

echo "Installer ISO: $root/result-bootstrap/iso/"
