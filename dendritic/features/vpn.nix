{
  flake.aspects.vpn = {
    description = "VPN clients and configuration";

    nixos = {pkgs, ...}: {
      environment.systemPackages = [pkgs.unstable.proton-vpn];
    };
  };
}
