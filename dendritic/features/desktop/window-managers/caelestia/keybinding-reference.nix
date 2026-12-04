# Render the effective (merged) bindings, including shared and host-specific
# bindings. Keep presentation logic out of the actual keybinding definitions.
{
  flake.modules.homeManager.caelestia-keybinding-reference = {
    config,
    lib,
    osConfig,
    pkgs,
    ...
  }: let
    settings = config.wayland.windowManager.hyprland.settings;
    dwindle = osConfig.local.wm.hyprland.layout == "dwindle";
    formatBinding = binding: let
      chord = lib.replaceStrings ["SUPER"] ["Super"] (builtins.elemAt binding._args 0);
      options = builtins.elemAt binding._args 2;
      notes =
        lib.optional (options.repeating or false) "repeats"
        ++ lib.optional (options.locked or false) "also while locked"
        ++ lib.optional (options.release or false) "on release";
      annotation = lib.optionalString (notes != []) " (${lib.concatStringsSep "; " notes})";
    in "${chord}  —  ${options.description}${annotation}";

    header = ''
      DESKTOP KEYBINDINGS — typed symbols, not QWERTY keycaps
      Super + ? opens this reference; Escape closes it. Search to filter.
      Super alone opens the application launcher on release (not after a chord).
      M / N / E / I = left / down / up / right; Shift moves windows.
      Super + Shift + number moves AND follows the window.
      Super + Shift + P pseudotiles: preferred-size window inside its tile.
      Recording sound = desktop/output audio, not microphone.
      Plain Ctrl+P stays with applications. No clipboard/recent-file tracking.

    '';

    resizeHelp = ''

      RESIZE MODE (Super + R)
      M / Left: narrower; I / Right: wider; E / Up: shorter; N / Down: taller.
      Escape or Enter: return to normal bindings.
    '';
  in {
    config = lib.mkIf config.local.desktop.caelestia.enable {
      xdg.configFile."caelestia/keybindings.txt".source = pkgs.writeText "desktop-keybindings.txt" (
        header
        + lib.concatMapStringsSep "\n" formatBinding settings.bind
        + lib.optionalString dwindle resizeHelp
      );
    };
  };
}
