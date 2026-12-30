{
  flake-file.inputs.ncro = {
    url = "github:manic-systems/ncro";
    inputs.nixpkgs.follows = "nixpkgs";
  };

  flake.aspects.ncro = {
    description = "Binary Cache Manager";
    nixos = {
      inputs,
      lib,
      ...
    }: {
      imports = [inputs.ncro.nixosModules.default];
      services.ncro = {
        enable = true;
        settings.upstreams = [
          {
            url = "https://cache.nixos.org";
            public_key = "cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY=";
          }
          {
            url = "https://nix-community.cachix.org";
            public_key = "nix-community.cachix.org-1:mB9FSh9qf2dCimDSUo8Zy7bkq5CX+/rkCWyvRCYg3Fs=";
          }
          {
            url = "https://ncro.cachix.org";
            public_key = "ncro.cachix.org-1:xTDe41J3muUG8EH8Soe6HI4RZcWkEZd3Vhg+M6abUis=";
          }
          {
            url = "https://devenv.cachix.org";
            public_key = "devenv.cachix.org-1:w1cLUi8dv3hnoSPGAuibQv+f9TZLr6cv/Hm9XgU50cw=";
          }
          # {
          #   url = "https://wezterm.cachix.org";
          #   public_key = "wezterm.cachix.org-1:kAbhjYUC9qvblTE+s7S+kl5XM1zVa4skO+E/1IDWdH0=";
          # }
        ];
      };
      nix.settings.substituters = lib.mkForce ["http://localhost:8080"];
    };
  };
}
