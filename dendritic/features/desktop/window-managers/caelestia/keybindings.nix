{
  flake.modules.homeManager.caelestia-keybindings = {
    config,
    lib,
    osConfig,
    pkgs,
    ...
  }: let
    cfg = config.local.desktop.caelestia;
    dwindle = osConfig.local.wm.hyprland.layout == "dwindle";
    screenshots = config.home.sessionVariables.CAELESTIA_SCREENSHOTS_DIR;
    # Small local helpers keep bindings declarative without a separate library.
    dispatch = name: args:
      lib.generators.mkLuaInline "hl.dsp.${name}(${lib.optionalString (args != null) (lib.generators.toLua {} args)})";
    bind = key: description: action: {
      _args = [key action {inherit description;}];
    };
    exec = key: description: command:
      bind key description (dispatch "exec_cmd" command);
    global = key: description: shortcut:
      bind key description (dispatch "global" shortcut);
    withOptions = options: binding: {
      _args = lib.take 2 binding._args ++ [(builtins.elemAt binding._args 2 // options)];
    };

    areaScreenshot = pkgs.writeShellApplication {
      name = "area-screenshot";
      runtimeInputs = with pkgs; [python3 grim slurp wl-clipboard libnotify];
      text = ''
        export CAELESTIA_SCREENSHOTS_DIR=${lib.escapeShellArg screenshots}
        exec python3 ${./area-screenshot.py} "$@"
      '';
    };
    windowPicker = pkgs.writeShellApplication {
      name = "window-picker";
      runtimeInputs = with pkgs; [python3 fuzzel libnotify];
      text = ''
        exec python3 ${./window-picker.py} "$@"
      '';
    };

    showReference = lib.concatStringsSep " " [
      "${pkgs.fuzzel}/bin/fuzzel --dmenu"
      "--width=100 --lines=24 --font='monospace:size=11'"
      "--prompt='Keybindings (Escape closes)> '"
      "< ${lib.escapeShellArg "${config.xdg.configHome}/caelestia/keybindings.txt"}"
      "> /dev/null"
    ];
  in {
    config = lib.mkIf cfg.enable {
      home.sessionVariables.FILE_BROWSER = lib.mkDefault "yazi";

      wayland.windowManager.hyprland = {
        settings = {
          bind = lib.mkAfter (
            [
              (global "SUPER + L" "Lock screen" "caelestia:lock")
              (exec "XF86AudioPlay" "Media play/pause" "playerctl play-pause")
              (exec "XF86AudioNext" "Next media track" "playerctl next")
              (exec "XF86AudioPrev" "Previous media track" "playerctl previous")
              # Shell and desktop utilities
              (global "SUPER + C" "Clear notifications" "caelestia:clearNotifs")
              (exec "SUPER + SHIFT + C" "Copy selected colour" "hyprpicker -a")
              (global "CTRL + ALT + Delete" "Session menu" "caelestia:session")
              (global "SUPER + CTRL + B" "Sidebar" "caelestia:sidebar")
              (global "SUPER + K" "Toggle shell panels" "caelestia:showall")
              (exec "SUPER + period" "Emoji picker" "caelestia emoji -p")

              # Screenshots: selected area / immediate save / focused monitor
              (exec "Print" "Copy area and offer Save" "${areaScreenshot}/bin/area-screenshot")
              (exec "SHIFT + Print" "Copy and save area" "${areaScreenshot}/bin/area-screenshot --save")
              (exec "SUPER + Print" "Copy focused monitor and offer Open or Save" "monitor-screenshot")
              (global "SUPER + SHIFT + S" "Frozen area to clipboard" "caelestia:screenshotFreezeClip")
              (global "SUPER + SHIFT + ALT + S" "Annotate area in Swappy" "caelestia:screenshot")

              # Recording toggles; sound captures output audio, not microphone
              (exec "CTRL + ALT + R" "Toggle focused-monitor recording without audio" "caelestia record")
              (exec "SUPER + ALT + R" "Toggle focused-monitor recording with output audio" "caelestia record -s")

              # Existing file browser and searchable running-window picker
              (exec "SUPER + P" "File browser" "app2unit -s a kitty --directory ${lib.escapeShellArg config.home.homeDirectory} -e ${lib.escapeShellArg config.home.sessionVariables.FILE_BROWSER}")
              (exec "SUPER + space" "Running-window picker" "${windowPicker}/bin/window-picker")

              # Super+?: Hyprland matches the unshifted slash symbol on US/Colemak.
              (exec "SUPER + SHIFT + slash" "Keybinding reference - Super plus question mark" showReference)
            ]
            ++ lib.optional dwindle (bind "SUPER + R" "Enter resize mode - Escape or Enter exits" (dispatch "submap" "resize"))
            # A release binding on a modifier only fires when used alone.
            ++ map (
              key:
                withOptions {release = true;}
                (exec "SUPER + ${key}" "Application launcher on Super alone" "caelestia shell drawers toggle launcher")
            ) ["Super_L" "Super_R"]
            ++ map (withOptions {
              locked = true;
              repeating = true;
            }) [
              (exec "XF86AudioRaiseVolume" "Volume +5%" "wpctl set-volume @DEFAULT_AUDIO_SINK@ 5%+")
              (exec "XF86AudioLowerVolume" "Volume -5%" "wpctl set-volume @DEFAULT_AUDIO_SINK@ 5%-")
            ]
            ++ [
              (withOptions {locked = true;} (exec "XF86AudioMute" "Toggle output mute" "wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle"))
            ]
            ++ lib.optionals cfg.showBrightness (map (withOptions {
                locked = true;
                repeating = true;
              }) [
                (exec "XF86MonBrightnessDown" "Brightness -5%" "brightnessctl set 5%-")
                (exec "XF86MonBrightnessUp" "Brightness +5%" "brightnessctl set 5%+")
              ])
          );
        };

        # Resize mode is deliberately dwindle-only. Preserve M/N/E/I directions
        # and their arrow aliases; always return to the default submap afterward.
        submaps.resize = lib.mkIf dwindle {
          settings.bind =
            map (withOptions {repeating = true;}) (
              lib.concatMap (direction:
                map (
                  key:
                    bind key "Resize active window" (dispatch "window.resize" {
                      inherit (direction) x y;
                      relative = true;
                    })
                )
                direction.keys) [
                {
                  keys = ["M" "left"];
                  x = -30;
                  y = 0;
                }
                {
                  keys = ["N" "down"];
                  x = 0;
                  y = 30;
                }
                {
                  keys = ["E" "up"];
                  x = 0;
                  y = -30;
                }
                {
                  keys = ["I" "right"];
                  x = 30;
                  y = 0;
                }
              ]
            )
            ++ map (key: bind key "Exit resize mode" (dispatch "submap" "reset")) ["Escape" "Return"];
        };
      };

      home.packages = [areaScreenshot windowPicker];
    };
  };
}
