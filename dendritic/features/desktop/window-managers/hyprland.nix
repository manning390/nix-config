{
  flake.aspects = {aspects, ...}: {
    hyprland = {
      description = "The wayland desktop compositor";
      includes = with aspects; [gtk];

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
        inherit (import ./_hyprland-bindings.nix {inherit lib;}) bind exec;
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
            bind = let
              cfg = osConfig.local.wm.hyprland;
              directions = {
                l = {
                  arrow = "left";
                  vi = "M";
                };
                r = {
                  arrow = "right";
                  vi = "I";
                };
                u = {
                  arrow = "up";
                  vi = "E";
                };
                d = {
                  arrow = "down";
                  vi = "N";
                };
              };
              dwindleBinds =
                [(bind "SUPER + T" "Toggle split direction" ''hl.dsp.layout("togglesplit")'' {})]
                ++ builtins.concatLists (builtins.attrValues (
                  builtins.mapAttrs (_dir: keys: [
                    (bind "SUPER + ${keys.arrow}" "Focus ${keys.arrow}" ''hl.dsp.focus({ direction = "${keys.arrow}" })'' {})
                    (bind "SUPER + ${keys.vi}" "Focus ${keys.arrow}" ''hl.dsp.focus({ direction = "${keys.arrow}" })'' {})
                    (bind "SUPER + SHIFT + ${keys.arrow}" "Move window ${keys.arrow}" ''hl.dsp.window.move({ direction = "${keys.arrow}" })'' {})
                    (bind "SUPER + SHIFT + ${keys.vi}" "Move window ${keys.arrow}" ''hl.dsp.window.move({ direction = "${keys.arrow}" })'' {})
                  ])
                  directions
                ));
              scrollingBinds =
                lib.concatLists (lib.mapAttrsToList (dir: keys: [
                    (bind "SUPER + ${keys.vi}" "Focus ${keys.arrow}" ''hl.dsp.layout("focus ${dir}")'' {})
                    (bind "SUPER + SHIFT + ${keys.vi}" "Move ${keys.arrow}" (
                      if dir == "l" || dir == "r"
                      then ''hl.dsp.layout("swapcol ${dir}")''
                      else ''hl.dsp.window.move({ direction = "${keys.arrow}" })''
                    ) {})
                  ])
                  directions)
                ++ [
                  (bind "SUPER + SHIFT + up" "Grow column" ''hl.dsp.layout("colresize +conf")'' {})
                  (bind "SUPER + SHIFT + down" "Shrink column" ''hl.dsp.layout("colresize -conf")'' {})
                ];
              # Super + [Shift +] {1..0} switches/moves to workspace {1..10}.
              workspaceBinds = builtins.concatLists (builtins.genList (
                  x: let
                    ws = let
                      c = (x + 1) / 10;
                    in
                      toString (x + 1 - (c * 10));
                  in [
                    (bind "SUPER + ${ws}" "Workspace ${toString (x + 1)}" "hl.dsp.focus({ workspace = ${toString (x + 1)} })" {})
                    (bind "SUPER + SHIFT + ${ws}" "Move window to workspace ${toString (x + 1)} and follow" "hl.dsp.window.move({ workspace = ${toString (x + 1)}, follow = true })" {})
                  ]
                )
                10);
            in
              [
                (exec "SUPER + RETURN" "Terminal (Kitty)" "app2unit -s a kitty" {})
                (bind "SUPER + ${cfg.closeKey}" "Close active window" "hl.dsp.window.close()" {})
                (exec "ALT + F4" "Interactive kill mode (not ordinary close)" "hyprctl kill" {})
                (bind "SUPER + SHIFT + Q" "Exit compositor immediately" "hl.dsp.exit()" {})
                (bind "SUPER + V" "Toggle floating" ''hl.dsp.window.float({ action = "toggle" })'' {})
                (bind cfg.pseudotileChord "Toggle pseudotiling" "hl.dsp.window.pseudo()" {})
                (bind "SUPER + F" "Toggle fullscreen" "hl.dsp.window.fullscreen()" {})
                (bind "SUPER + TAB" "Previous/current window" "hl.dsp.focus({ last = true })" {})
              ]
              ++ lib.optionals cfg.defaultScreenshots [
                # Screen shots
                (exec "Print" "Copy screenshot area" "app2unit -s a grimblast --notify copy area" {})
                (exec "SHIFT + Print" "Copy and save screenshot area" "app2unit -s a grimblast --notify copysave area" {})
              ]
              ++ (
                if cfg.layout == "dwindle"
                then dwindleBinds
                else []
              )
              ++ (
                if cfg.layout == "scrolling"
                then scrollingBinds
                else []
              )
              ++ workspaceBinds
              ++ [
                (bind "SUPER + mouse:272" "Drag window" "hl.dsp.window.drag()" {mouse = true;})
                (bind "SUPER + mouse:273" "Resize window with mouse" "hl.dsp.window.resize()" {mouse = true;})
                (bind "SUPER + ALT + mouse:272" "Resize window with mouse" "hl.dsp.window.resize()" {mouse = true;})
              ];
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
