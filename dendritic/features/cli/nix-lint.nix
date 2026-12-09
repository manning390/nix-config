{
  flake.aspects.nix-lint.homeManager = {pkgs, ...}: {
    home.packages = [
      pkgs.statix
      pkgs.deadnix
    ];
  };
}
