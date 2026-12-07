{
  flake.aspects.utilities = {
    nixos = {pkgs, ...}: {
      environment.systemPackages = with pkgs; [
        aria2
        fastfetch
        eza
        fzf
        stow
        zip
        unzip
        p7zip
        htop
        pciutils
        just
        xdg-utils
        xclip
      ];
    };

    homeManager = {pkgs, ...}: {
      home.packages = [
        (pkgs.writeShellApplication {
          name = "copy";
          runtimeInputs = with pkgs; [wl-clipboard xclip];
          text =
            # bash
            ''
              # Shared stdin-to-clipboard command for Wayland, WSL, and X11.
              if [[ -n "''${WAYLAND_DISPLAY:-}" ]] && command -v wl-copy >/dev/null; then
                exec wl-copy "$@"
              elif command -v clip.exe >/dev/null; then
                exec clip.exe "$@"
              elif [[ -n "''${DISPLAY:-}" ]] && command -v xclip >/dev/null; then
                exec xclip -selection clipboard "$@"
              else
                echo "No clipboard available (Wayland, WSL, or X11 required)." >&2
                exit 1
              fi
            '';
        })
      ];

      programs = {
        man.enable = true;
        bat = {
          enable = true;
          # configs wip
        };
        fd.enable = true; # says doesn't exist?
        btop.enable = true;
        jq.enable = true;
      };
    };
  };
}
