{inputs, ...}: {
  perSystem = {
    pkgs,
    system,
    ...
  }: {
    devShells.default = pkgs.mkShell {
      packages = with pkgs; [
        just
        nixos-rebuild
        nix-output-monitor
        sops
        ssh-to-age
        openssh
        (python3.withPackages (ps: [ps.ruamel-yaml]))
        inputs.deploy-rs.packages.${system}.default
      ];
    };
    formatter = pkgs.writeShellScriptBin "alejandra" ''
      exec ${pkgs.alejandra}/bin/alejandra --quiet "$@"
    '';
  };
}
