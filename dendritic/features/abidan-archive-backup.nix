{
  flake.aspects.abidan-archive-backup = {
    description = "Pull and verify completed Archive and MediaWiki recovery bundles.";

    nixos = {
      config,
      lib,
      pkgs,
      ...
    }: let
      cfg = config.local.abidan-archive-backup;
      settings = pkgs.writeText "abidan-backup-pull-settings.json" (builtins.toJSON {
        inherit (cfg) host port user storagePath retain maxAgeHours knownHostsFile;
      });
      pull = pkgs.writeShellApplication {
        name = "abidan-backup-pull";
        runtimeInputs = [pkgs.python3 pkgs.openssh];
        text = ''
          exec python3 ${./abidan-archive-backup/pull.py} ${settings} "$@"
        '';
      };
      serviceConfig = {
        Type = "oneshot";
        User = "root";
        UMask = "0077";
        StateDirectory = "abidan-backup-pull";
        StateDirectoryMode = "0700";
        ProtectSystem = "strict";
        ProtectHome = true;
        PrivateTmp = true;
        NoNewPrivileges = true;
        ReadWritePaths = [cfg.storagePath];
        Nice = 10;
        IOSchedulingClass = "idle";
      };
    in {
      options.local.abidan-archive-backup = {
        enable = lib.mkEnableOption "verified pull backups from the Abidan server";
        host = lib.mkOption {
          type = lib.types.str;
          default = "";
          description = "Server hostname or IPv4 address, without SSH config aliases.";
        };
        port = lib.mkOption {
          type = lib.types.port;
          default = 22;
        };
        user = lib.mkOption {
          type = lib.types.str;
          default = "abidan-backup";
        };
        storagePath = lib.mkOption {
          type = lib.types.str;
          default = "/bulk/backups/abidan-archive";
          description = "Private download directory; include this in encrypted Restic backups.";
        };
        identityFile = lib.mkOption {
          type = lib.types.str;
          default = "/run/secrets/abidan_backup_ssh_key";
          description = "Dedicated SSH private key, provisioned separately and loaded as a systemd credential.";
        };
        knownHostsFile = lib.mkOption {
          type = lib.types.str;
          default = "/etc/ssh/abidan-backup-known-hosts";
          description = "File containing the independently verified server host key.";
        };
        schedule = lib.mkOption {
          type = lib.types.str;
          default = "hourly";
        };
        retain = lib.mkOption {
          type = lib.types.ints.positive;
          default = 30;
          description = "Maximum completed bundles retained locally, independently of server deletions.";
        };
        maxAgeHours = lib.mkOption {
          type = lib.types.ints.positive;
          default = 36;
          description = "Fail if the latest captured backup is older than this, even if transfer succeeded.";
        };
        failureUnits = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = [];
          description = "Notification units started on pull failures or stale backups.";
        };
      };

      config = lib.mkIf cfg.enable {
        assertions = [
          {
            assertion =
              cfg.host
              != ""
              && !(lib.hasPrefix "-" cfg.host)
              && builtins.match "[A-Za-z0-9._:-]+" cfg.host != null;
            message = "Set local.abidan-archive-backup.host to the Abidan server hostname or IP.";
          }
          {
            assertion =
              cfg.storagePath
              != "/"
              && lib.all (path: lib.hasPrefix "/" path)
              [cfg.storagePath cfg.identityFile cfg.knownHostsFile];
            message = "Abidan backup storage and credential paths must be absolute.";
          }
        ];
        systemd.tmpfiles.rules = ["d ${cfg.storagePath} 0700 root root - -"];
        systemd.services.abidan-archive-backup = {
          description = "Pull and verify all unseen Archive and MediaWiki backups";
          wants = ["network-online.target"];
          after = ["network-online.target"];
          onFailure = cfg.failureUnits;
          unitConfig.RequiresMountsFor = [cfg.storagePath];
          serviceConfig =
            serviceConfig
            // {
              LoadCredential = ["ssh-key:${cfg.identityFile}"];
              ExecStart = "${lib.getExe pull} pull";
              TimeoutStartSec = "6h";
            };
        };
        systemd.services.abidan-archive-backup-freshness = {
          description = "Check the age of locally stored Archive and MediaWiki backups";
          onFailure = cfg.failureUnits;
          unitConfig.RequiresMountsFor = [cfg.storagePath];
          serviceConfig =
            serviceConfig
            // {
              ExecStart = "${lib.getExe pull} check";
              # The check shares a lock with transfers, whose timeout is six hours.
              TimeoutStartSec = "7h";
            };
        };
        systemd.timers = {
          abidan-archive-backup = {
            wantedBy = ["timers.target"];
            timerConfig = {
              OnCalendar = cfg.schedule;
              Persistent = true;
              RandomizedDelaySec = "5min";
            };
          };
          abidan-archive-backup-freshness = {
            wantedBy = ["timers.target"];
            timerConfig = {
              OnCalendar = "hourly";
              Persistent = true;
            };
          };
        };
      };
    };
  };
}
