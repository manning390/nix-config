{
  flake.aspects = {
    git = {
      nixos = {
        pkgs,
        lib,
        config,
        ...
      }: let
        cfg = config.local.git;
      in {
        options.local.git = {
          enable = lib.mkEnableOption "Enables git";
          email = lib.mkOption {
            type = lib.types.singleLineStr;
            default = config.local.identity.email;
            description = "User level default email";
          };
          includeFile = lib.mkOption {
            type = lib.types.nullOr lib.types.path;
            default = null;
            description = "
              Optional gitconfig fragment incuded after everything for global overrides.
              Ensure it follows git config INI format.
            ";
          };
          server = {
            enable = lib.mkEnableOption "Enable hosting git repositories";
            directory = lib.mkOption {
              type = lib.types.singleLineStr;
              default = "/home/git";
              description = "Where will the git repositoies be saved";
            };
            group = lib.mkOption {
              default = config.homelab.group;
              type = lib.types.singleLineStr;
              description = "The group the repos will be set under";
            };
            authorizedKeys = lib.mkOption {
              type = lib.types.listOf lib.types.singleLineStr;
              default = [];
            };
          };
        };

        config = lib.mkMerge [
          (lib.mkIf cfg.enable {
            environment.systemPackages = [pkgs.git];
          })
          (lib.mkIf (cfg.enable && cfg.server.enable) {
            users.users.git = {
              isSystemUser = true;
              group = cfg.server.group;
              home = cfg.server.directory;
              createHome = true;
              shell = "${pkgs.git}/bin/git-shell";
              openssh.authorizedKeys.keys = cfg.server.authorizedKeys;
            };
            users.groups."${cfg.server.group}" = {};
            services.openssh = {
              enable = true;
              extraConfig = ''
                Match user git
                  AllowTcpForwarding no
                  AllowAgentForwarding no
                  PasswordAuthentication no
                  PermitTTY no
                  X11Forwarding no
              '';
            };
            environment.systemPackages = [
              (pkgs.writeShellScriptBin "create-git-repo"
                /*
                bash
                */
                ''
                  set -euo pipefail

                  REPO_NAME="''${1:?Usage: create-git-repo <repo-name> [description]}"
                  DESCRIPTION="''${2:-}"
                  GIT_DIR="${cfg.server.directory}/$REPO_NAME.git"

                  if [ -d "$GIT_DIR" ]; then
                    echo "Error: Repository already exists at $GIT_DIR" >&2
                    exit 1
                  fi

                  echo "Creating bare git repository: $REPO_NAME"
                  ${pkgs.git}/bin/git init --bare "$GIT_DIR"
                  ${pkgs.coreutils}/bin/chown -R git:${cfg.server.group} "$GIT_DIR"
                  ${pkgs.coreutils}/bin/chmod -R 750 "$GIT_DIR"

                  if [ -n "$DESCRIPTION" ]; then
                    echo "$DESCRIPTION" > "$GIT_DIR/description"
                  fi

                  echo "Repository created at: $GIT_DIR"
                  echo "Clone with: git clone git@${config.networking.hostName}:$REPO_NAME.git"
                  echo "Set remote with: git remote add origin git@${config.networking.hostName}:$REPO_NAME.git"
                '')
            ];
          })
        ];
      };

      homeManager = {
        lib,
        osConfig,
        ...
      }: let
        cfg = osConfig.local.git;
      in
        lib.mkIf cfg.enable {
          programs.gh.enable = true;

          programs.git = {
            enable = true;

            includes = lib.optionals (cfg.includeFile != null) [
              {path = cfg.includeFile;}
            ];

            settings = {
              user.name = osConfig.local.identity.fullName;
              user.email = cfg.email;
              init.defaultBranch = "main";
              pull.rebase = false;
              push.autoSetupRemote = true;
              core.editor = "nvim";
              fetch.prune = true;
              github.user = "manning390";

              alias = let
                bash = text: "!bash -c ${lib.escapeShellArg text} -";
                script = name: bash (builtins.readFile (./scripts + "/${name}.sh"));
              in {
                # Everyday commands.
                st = "status";
                ci = "commit";
                ca = "commit --amend";
                co = "checkout";
                cp = "cherry-pick";
                br = "branch";
                unstage = "restore --staged";
                vi = "!nvim -c 'G'";

                # History.
                last = "log -1";
                tree = "log --all --graph --decorate --oneline";
                hist = "log --pretty=format:'%h %ad | %s%d [%an]' --graph --date=short";

                # Branches and pull requests.
                bc = bash ''branch=$(git symbolic-ref --quiet --short HEAD) && printf "%s" "$branch" | copy'';
                by = "bc";
                bm = script "branch-rename";
                fd = script "branch-find";
                pr = "!gh pr checkout";
                rent = script "pull-base";
                cull = script "branch-clean";

                # Commit and sync.
                yeet = bash ''git add --all && git commit "$@"'';
                yt = "yeet";
                yoink = "pull";
                yk = "yoink";
                yolo = script "force-push";

                clear = bash ''clear; echo "Good job."'';
              };
            };
          };
        };
    };
  };
}
