{
  flake.aspects = {aspects, ...}: {
    hyprland = {
      description = "The wayland desktop compositor";
      includes = with aspects; [gtk hyprland-keybindings];

      nixos = {
        config,
        lib,
        pkgs,
        ...
      }: let
        userShell = config.local.shells.userShell;
      in {
        options.local.wm.hyprland = {
          closeKey = lib.mkOption {
            type = lib.types.str;
            default = "C";
            description = "Symbolic key used with Super to close the active window.";
          };
          pseudotileChord = lib.mkOption {
            type = lib.types.str;
            default = "SUPER + P";
            description = "Hyprland modifier/key chord used to toggle pseudotiling.";
          };
          defaultScreenshots = lib.mkOption {
            type = lib.types.bool;
            default = true;
            description = "Use the historical Grimblast screenshot bindings.";
          };
          layout = lib.mkOption {
            type = lib.types.enum ["dwindle" "scrolling" "master"];
            default = "dwindle";
            example = "scrolling";
          };
          devices = lib.mkOption {
            type = lib.types.listOf lib.types.attrs;
            default = [];
            description = "Host-specific Hyprland input device configuration.";
          };
        };
        config = {
          programs.hyprland = {
            enable = true;
            withUWSM = true;
            xwayland.enable = true;
          };

          environment.systemPackages = with pkgs; [
            app2unit # similar to UWSM, daemon launcher, faster
            unstable.hyprpolkitagent # Escalate privileges
            wl-clipboard-rs
            grimblast
          ];

          programs.${userShell}.interactiveShellInit = ''
            if uwsm check may-start; then
              exec uwsm start hyprland-uwsm.desktop
            fi
          '';
        };
      };

      homeManager = {
        pkgs,
        lib,
        osConfig,
        ...
      }: let
        cursorName = "catppuccin-mocha-dark-cursors";
        cursorSize = 20;
      in {
        wayland.windowManager.hyprland = {
          enable = true;
          # UWSM owns the graphical-session lifecycle.
          systemd.enable = false;
          # Hyprland >= 0.57 no longer supports hyprland.conf.
          configType = "lua";
          settings = {
            device = osConfig.local.wm.hyprland.devices;
            monitor =
              lib.mapAttrsToList (name: value: let
                fields = lib.splitString "," value;
              in {
                output = name;
                mode = builtins.elemAt fields 0;
                position = builtins.elemAt fields 1;
                scale = builtins.fromJSON (builtins.elemAt fields 2);
              })
              osConfig.local.hardware.monitors;
            config.general = {
              gaps_in = 5;
              gaps_out = 10;
              border_size = 2;
              col.active_border = lib.mkDefault {
                colors = ["rgba(33ccffee)" "rgba(00ff99ee)"];
                angle = 45;
              };
              col.inactive_border = lib.mkDefault "rgba(595959aa)";
              layout = osConfig.local.wm.hyprland.layout;
              allow_tearing = false;
            };
            config.decoration = {
              rounding = 10;
              # blur = {
              #   enabled = true;
              #   size = 3;
              #   passes = 1;
              # };
              shadow = {
                enabled = true;
                color = lib.mkDefault "rgba(1a1a1aee)";
              };
            };

            config.dwindle = {
              preserve_split = true;
            };
            window_rule = [
              {
                match.class = "^(nwg-look)$";
                float = true;
              }
              {
                match.class = "^(pavucontrol)$";
                float = true;
              }
              {
                match.class = "^(xwaylandvideobridge)$";
                opacity = "0.0 override 0.0 override";
                no_anim = true;
                max_size = "1 1";
                no_blur = true;
                no_focus = true;
              }
            ];
          };
        };

        home.pointerCursor = {
          enable = true;
          gtk.enable = true;
          package = pkgs.unstable.catppuccin-cursors.mochaDark;
          name = cursorName;
          size = cursorSize;
        };

        # Hint electron to use wayland
        home.sessionVariables.NIXOS_OZONE_WL = "1";

        home.file.".config/uwsm/env".text =
          /*
          bash
          */
          ''
            export GTK_BACKEND=wayland,x11,*
            export QT_QPA_PLATFORM='wayland;xcb'
            export SDL_VIDEODRIVER=wayland
            export CLUTTER_BACKEND=wayland
            export XCURSOR_THEME=${cursorName}
            export XCURSOR_SIZE=${toString cursorSize}
            export APP2UNIT_SLICES='a=app-graphical.slice b=background-graphical.slice s=session-graphical.slice'
            export APP2UNIT_TYPE=scope
          '';
      };
    };
  };
}
