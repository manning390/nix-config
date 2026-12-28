let
  hostname = "sage";
  user = "pch";
in {
  local.hosts.${hostname} = {
    type = "wsl";
    stateVersion = "25.11";
  };
  flake.aspects = {aspects, ...}: {
    ${hostname} = {
      description = "WSL HP Z book work laptop";

      includes = with aspects; [
        base
        (homeManager._.users user)
        docker
        jira
        nix-index
        herdr
        ai
      ];

      nixos = {
        config,
        pkgs,
        ...
      }: {
        imports = [
          (import ./_sops.nix {inherit user;}) # Passing some scope, this file is special
        ];

        local = {
          ai = {
            opencode.enable = true;
            codex.enable = true;
            litellm.enable = true;
          };
          kitty.enable = false;
          wsl.windowsUser = "msmanning";
          shells = {
            systemShell = "zsh";
            userShell = "zsh";
          };
          git.includeFile = config.sops.templates."gitconfig".path;
        };

        environment.systemPackages = with pkgs; [
          gh
          python3
          gcc
          gnumake
        ];

        systemd.tmpfiles.rules = [
          "L+ /usr/bin/bash - - - - /run/current-system/sw/bin/bash"
        ];

        environment.sessionVariables = {
          COLEMAK = "1";
          NIXCONFIG = "/home/${user}/Code/nix/nix-config";
        };

        environment.shellAliases = {
          whostname = "echo 'AP1H85254WLR' | clip.exe";
        };
      };

      homeManager = {pkgs, ...}: {
        imports = [
          ./_daily_logging.nix
          ./_opencode_backup.nix
        ];
        programs.opencode.settings = {
          model = "litellm/gpt-6.1-sol";
          policies = [
            {
              action = "provider.use";
              resource = "opencode";
              effect = "deny";
            }
          ];
        };
        home.sessionVariables = {
          BROWSER = "${pkgs.wsl-open}/bin/wsl-open";
          BROWSER_PROFILE = "default-release";
          PATH = "$HOME/.local/bin:$PATH";
          # Company gateway; SSO credentials remain managed by `lite login`.
          LITELLM_PROXY_URL = "https://gateway.ai-infra.sage.com";
        };
      };
    };
  };
}
