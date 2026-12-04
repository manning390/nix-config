{
  flake.aspects.hyprland-keybindings = {
    description = "Shared Hyprland navigation and window bindings";
    homeManager = {
      lib,
      osConfig,
      ...
    }: let
      cfg = osConfig.local.wm.hyprland;
      # Keep dispatcher arguments as Nix values; serialize Lua in one place.
      dispatch = name: args:
        lib.generators.mkLuaInline "hl.dsp.${name}(${lib.optionalString (args != null) (lib.generators.toLua {} args)})";
      bind = key: description: action: {
        _args = [key action {inherit description;}];
      };
      exec = key: description: command:
        bind key description (dispatch "exec_cmd" command);
      withOptions = options: binding: {
        _args = lib.take 2 binding._args ++ [(builtins.elemAt binding._args 2 // options)];
      };

      # Arrow names and their Colemak navigation symbols.
      directions = {
        down = "N";
        left = "M";
        right = "I";
        up = "E";
      };

      dwindle =
        [
          (bind "SUPER + T" "Toggle split direction" (dispatch "layout" "togglesplit"))
        ]
        ++ lib.concatLists (lib.mapAttrsToList (direction: key: let
            focus = dispatch "focus" {inherit direction;};
            move = dispatch "window.move" {inherit direction;};
          in [
            (bind "SUPER + ${direction}" "Focus ${direction}" focus)
            (bind "SUPER + ${key}" "Focus ${direction}" focus)
            (bind "SUPER + SHIFT + ${direction}" "Move window ${direction}" move)
            (bind "SUPER + SHIFT + ${key}" "Move window ${direction}" move)
          ])
          directions);

      scrolling =
        lib.concatLists (lib.mapAttrsToList (direction: key: let
            short = builtins.substring 0 1 direction;
            move =
              if builtins.elem direction ["left" "right"]
              then dispatch "layout" "swapcol ${short}"
              else dispatch "window.move" {inherit direction;};
          in [
            (bind "SUPER + ${key}" "Focus ${direction}" (dispatch "layout" "focus ${short}"))
            (bind "SUPER + SHIFT + ${key}" "Move ${direction}" move)
          ])
          directions)
        ++ [
          (bind "SUPER + SHIFT + up" "Grow column" (dispatch "layout" "colresize +conf"))
          (bind "SUPER + SHIFT + down" "Shrink column" (dispatch "layout" "colresize -conf"))
        ];

      workspaces = lib.concatMap (workspace: let
        key = toString (lib.mod workspace 10);
        name = toString workspace;
      in [
        (bind "SUPER + ${key}" "Workspace ${name}" (dispatch "focus" {inherit workspace;}))
        (bind "SUPER + SHIFT + ${key}" "Move window to workspace ${name} and follow" (dispatch "window.move" {
          inherit workspace;
          follow = true;
        }))
      ]) (lib.range 1 10);
    in {
      wayland.windowManager.hyprland.settings.bind =
        [
          (exec "SUPER + RETURN" "Terminal (Kitty)" "app2unit -s a kitty")
          (bind "SUPER + ${cfg.closeKey}" "Close active window" (dispatch "window.close" null))
          (exec "ALT + F4" "Interactive kill mode (not ordinary close)" "hyprctl kill")
          (bind "SUPER + SHIFT + Q" "Exit compositor immediately" (dispatch "exit" null))
          (bind "SUPER + V" "Toggle floating" (dispatch "window.float" {action = "toggle";}))
          (bind cfg.pseudotileChord "Toggle pseudotiling" (dispatch "window.pseudo" null))
          (bind "SUPER + F" "Toggle fullscreen" (dispatch "window.fullscreen" null))
          (bind "SUPER + TAB" "Previous/current window" (dispatch "focus" {last = true;}))
        ]
        ++ lib.optionals cfg.defaultScreenshots [
          (exec "Print" "Copy screenshot area" "app2unit -s a grimblast --notify copy area")
          (exec "SHIFT + Print" "Copy and save screenshot area" "app2unit -s a grimblast --notify copysave area")
        ]
        ++ lib.optionals (cfg.layout == "dwindle") dwindle
        ++ lib.optionals (cfg.layout == "scrolling") scrolling
        ++ workspaces
        ++ map (withOptions {mouse = true;}) [
          (bind "SUPER + mouse:272" "Drag window" (dispatch "window.drag" null))
          (bind "SUPER + mouse:273" "Resize window with mouse" (dispatch "window.resize" null))
          (bind "SUPER + ALT + mouse:272" "Resize window with mouse" (dispatch "window.resize" null))
        ];
    };
  };
}
