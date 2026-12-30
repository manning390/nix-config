{self, ...}: let
  hostname = "mado";
  user = "pch";
in {
  local.hosts.${hostname} = {
    type = "wsl";
    stateVersion = "24.11";
  };
  flake.aspects = {aspects, ...}: {
    ${hostname} = {
      description = "WSL Peach juicebox desktop";
      includes = with aspects; [
        base
        (homeManager._.users user)
        nix-index
        caddy-local-ca
        ai
      ];

      nixos = {
        config,
        pkgs,
        ...
      }: {
        local = {
          ai.opencode.enable = true;
          shells = {
            systemShell = "zsh";
            userShell = "zsh";
          };
          wsl.windowsUser = "Railalis";
          ssh = {
            enable = true;
            users = {
              "${user}" = {
                connectTo = ["pch@sentry" "pch@glaciem" "ruby@ruby"];
                extraHosts = {
                  "github.com" = {
                    hostname = "github.com";
                    user = "git";
                    identityFile = "github";
                  };
                  "glaciem.git" = {
                    hostname = config.local.lan.hosts.glaciem;
                    user = "forgejo";
                    identityFile = "${user}@${hostname}";
                    extraOptions.Port = self.nixosConfigurations.glaciem.config.homelab.services.forgejo.sshPort;
                  };
                };
              };
            };
          };
        };

        environment.systemPackages = with pkgs; [
          bash
        ];
        systemd.tmpfiles.rules = [
          "L+ /usr/bin/bash - - - - /run/current-system/sw/bin/bash"
        ];

        environment.sessionVariables = {
          COLEMAK = "1";
          NIXCONFIG = "/home/${user}/Code/nix/nix-config";
        };
      };

      homeManager = {pkgs, ...}: {
        home.packages = with pkgs; [unstable.ani-cli];
      }; # Required for included homeMager modules to be imported
    };
  };
}
