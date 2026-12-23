{
  lib,
  pkgs,
  modulesPath,
  ...
}: let
  # The build helper supplies only public material in an isolated source tree.
  publicKeys = lib.pipe ./authorized_keys [
    builtins.readFile
    (lib.splitString "\n")
    (lib.filter (line: line != "" && !(lib.hasPrefix "#" line)))
  ];
  remoteDaemon = pkgs.writeShellScriptBin "bootstrap-nix-daemon" ''
    exec /run/wrappers/bin/sudo -n ${pkgs.nix}/bin/nix-daemon "$@"
  '';
in {
  imports = [(modulesPath + "/installer/cd-dvd/installation-cd-minimal.nix")];

  networking.hostName = "bootstrap";
  networking.networkmanager.enable = true;
  networking.wireless.enable = lib.mkForce false;
  services.openssh = {
    enable = true;
    openFirewall = true;
    settings = {
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
      PermitEmptyPasswords = false;
      PermitRootLogin = "no";
      AllowUsers = ["nixos"];
    };
  };
  users.users.nixos.openssh.authorizedKeys.keys = publicKeys;
  security.sudo.wheelNeedsPassword = lib.mkForce false;
  nix.settings = {
    experimental-features = ["nix-command" "flakes"];
    trusted-users = ["root" "nixos"];
  };
  environment.systemPackages = with pkgs; [
    sops
    ssh-to-age
    remoteDaemon
  ];
  environment.etc."bootstrap-installer".text = "nix-config-bootstrap-v1\n";
  environment.shellAliases.ssh-fingerprints = ''for key in /etc/ssh/ssh_host_*_key.pub; do ssh-keygen -lf "$key"; done'';
  services.getty.helpLine = ''
    Connect networking; SSH login is nixos using the bootstrap key.
    Find this target's IP:
      ip -brief address
    Compare the matching server fingerprint when connecting:
      ssh-fingerprints
  '';
}
