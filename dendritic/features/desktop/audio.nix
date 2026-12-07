{
  flake.aspects.audio = {
    nixos = {pkgs, ...}: {
      services.pulseaudio.enable = false;
      security.rtkit.enable = true;

      services.pipewire = {
        enable = true;
        alsa.enable = true;
        pulse.enable = true;
      };

      environment.systemPackages = with pkgs; [
        pipewire.jack # Use pw-jack <application> for JACK clients, not global LD_LIBRARY_PATH.
        headsetcontrol # minor support for G733 Logi headset
        ncpamixer # Audio levels cli
      ];

      environment.shellAliases = {
        sound = "ncpamixer";
        led = "headsetcontrol -l 0";
      };
    };
  };
}
