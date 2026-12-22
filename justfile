alias fmt := format
alias c := check
alias b := build

# Format nix files
format:
  nix fmt

# Check if flake compiles
check:
  @just flake
  nix flake check

build:
  nh os switch .

flake:
  nix run .#write-flake

update:
  @just flake
  nh os switch . --update

# List the dedicated editor pins and enabled external plugin inputs.
nvim-inputs:
  @nix eval --json .#nvim.updateInputs

# Update only the inputs owned by Neovim; rebuild separately when ready.
update-nvim:
  #!/usr/bin/env bash
  set -euo pipefail
  input_names="$(nix eval --raw .#nvim.updateInputs --apply 'builtins.concatStringsSep " "')"
  read -r -a inputs <<< "$input_names"
  nix flake update "${inputs[@]}"

new command *args:
  @just new-{{command}} {{args}}

new-host *args:
  ./scripts/generate-host.sh {{args}}

new-hardware hostname *args:
  ./scripts/generate-hardware.sh "{{hostname}}" {{args}}

# Build the generic installer using the established bootstrap public key.
build-bootstrap-iso:
  bash ./scripts/build-bootstrap-iso.sh

# Guided installation; SSH defaults to the bootstrap ISO's nixos user.
install-host hostname target_ip *args:
  python3 ./scripts/install-host.py "{{hostname}}" "{{target_ip}}" {{args}}

# Collect this host's hardware and refresh its documentation entry.
document-host:
  bash ./scripts/document-host.sh

# Build an installer ISO using a configured NixOS host as its source.
build-iso host:
  nixos-rebuild build-image --flake ".#{{host}}" --image-variant iso-installer

deploy host:
  nix develop -c bash ./scripts/deploy.sh "{{host}}"

deploy-dry host:
  nix develop -c bash ./scripts/deploy.sh "{{host}}" --dry-activate
