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
          litellm.url = lib.mkOption  {
            type = lib.types.singleLineStr;
          };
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
        settings.providers.litellm = lib.mkIf cfg.litellm.enable {
          name = "LiteLLM";
          package = "@opencode/ai/providers/openai-compatible";
          settings.baseURL = osConfig.local.ai.litellm.url;
          models =
            lib.genAttrs [
              "claude-haiku-5-5"
              "claude-opus-5-5"
              "claude-sonnet-5-5"
              "gpt-6.1-sol"
              "gpt-6.1-terra"
              "gpt-6.2-sol"
              "gpt-6-luna"
              "gpt-6-sol"
              "nova-micro"
            ] (_: {
              capabilities.tools = true;
            });
        };
      };
    };
  };
}
