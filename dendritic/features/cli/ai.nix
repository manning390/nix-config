{
  flake.aspects.ai = {
    description = "AI coding tools; the desktop jar of ghosts work has forced me to adopt.";

    nixos = {
      config,
      lib,
      pkgs,
      ...
    }: let
      cfg = config.local.ai;
    in {
      options.local.ai = {
        opencode.enable = lib.mkEnableOption "OpenCode";
        codex.enable = lib.mkEnableOption "Codex";
        litellm.enable = lib.mkEnableOption "LiteLLM";
      };

      config.environment.systemPackages = with pkgs;
        lib.optionals cfg.codex.enable [
          unstable.codex
          bubblewrap
        ];
    };

    homeManager = {
      lib,
      osConfig,
      pkgs,
      ...
    }: let
      cfg = osConfig.local.ai;
    in {
      home.packages = lib.optional cfg.litellm.enable pkgs.unstable.litellm;

      programs.opencode = lib.mkIf cfg.opencode.enable {
        enable = true;
        package = pkgs.unstable.opencode;
      };
    };
  };
}
