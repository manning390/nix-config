{
  self,
  inputs,
  ...
}: let
  hostname = "sentry";
  user = "pch";
in {
  local.hosts.${hostname} = {
    type = "nixos";
    stateVersion = "23.11";
  };
  flake.aspects = {aspects, ...}: {
    ${hostname} = {
      description = "Slim gray desktop gaming war machine";

      includes = with aspects; [
        base
        hardware
        (hardware._.hosts hostname)
        (homeManager._.users user)
        caelestia
        desktop
        discord
        gaming
        godot
        _1password
        abidan-archive-backup
        homelab
        nordvpn
        libreoffice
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
          # Work around unreliable resume until the hardware issue is diagnosed.
          desktop.caelestia.allowSuspend = false;
          desktop.caelestia.firefox.enable = true;
          wm.hyprland = {
            layout = "dwindle";
            devices = [
              {
                name = "zsa-technology-labs-voyager-keyboard";
                kb_layout = "us";
              }
            ];
          };
          hardware = {
            gpu.enable = true;

            # This will likely be changed in the future with different format
            monitors = {
              "HDMI-A-1" = "2560x1440@144,0x0,1"; # left
              "DP-1" = "2560x1440@144,2560x0,1"; # center
              "HDMI-A-2" = "2560x1440@144,5120x0,1"; #right
            };
          };
          shells = {
            systemShell = "zsh";
            userShell = "zsh";
          };
          sops.homeOnSeparatePartition = true;
          abidan-archive-backup.enable = false;
          nordvpn.enable = true;
          ssh = {
            enable = true;
            users."${user}" = {
              connectTo = ["pch@glaciem" "ruby@ruby"];
              authorizedKeys = ["pch@mado" "ruby@ruby"];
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

        homelab = {
          baseDomain = "glaciem.home";
          samba.client = {
            enable = true;
            mountOptions = builtins.concatStringsSep "," [
              "vers=3.1.1"
              "rw"
              "noperm"
              "uid=1000"
              "gid=100"
              "_netdev"
              "nofail"
              "x-systemd.automount"
              "x-systemd.idle-timeout=10min"
              "x-systemd.mount-timeout=10s"
            ];
          };
        };
        services.fwupd.enable = true;
        services.openssh = {
          enable = true;
          openFirewall = true;
          settings = {
            PermitRootLogin = "no";
          };
        };

        environment.systemPackages = with pkgs; [
          unstable.proton-vpn
        ];

        environment.sessionVariables.COLEMAK = "1";
      };

      # Required for included homeManager modules to be imported
      homeManager = {
        local = {
          desktop.caelestia = {
            enable = true;
            writableSettings = true;
            idle.suspendAfter = null;
            excludedScreens = ["HDMI-A-1" "HDMI-A-2"];
          };
        };

        home.sessionVariables = {
          PATH = "$HOME/.local/bin:$PATH";
          NIXCONFIG = "$HOME/Code/nix/nix-config";
        };
      };
    };
  };
}
