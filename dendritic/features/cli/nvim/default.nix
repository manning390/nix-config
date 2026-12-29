{
  flake-file.inputs = {
    nvim-nixpkgs.url = "github:nixos/nixpkgs/nixos-unstable";
    neovim-nightly-overlay = {
      url = "github:nix-community/neovim-nightly-overlay";
      inputs = {
        flake-parts.follows = "flake-parts";
        nixpkgs.follows = "nvim-nixpkgs";
      };
    };
  };

  flake.aspects.nvim = {
    description = "The goat editor";

    nixos = {inputs, ...}: {
      # Home Manager wraps the nightly editor with the host package set.
      # Keep that wrapper in sync with the editor's dedicated Nixpkgs input.
      nixpkgs.overlays = [
        (_: prev: {
          inherit (inputs.nvim-nixpkgs.legacyPackages.${prev.stdenv.hostPlatform.system}) wrapNeovimUnstable;
        })
      ];
    };

    homeManager = {
      inputs,
      nvimPkgs,
      pkgs,
      ...
    }: let
      neovim = inputs.neovim-nightly-overlay.packages.${pkgs.stdenv.hostPlatform.system}.default;
    in {
      programs.neovim = {
        enable = true;
        package = neovim;
        defaultEditor = true;
        viAlias = true;
        vimAlias = true;
        vimdiffAlias = true;
        withNodeJs = true;
        withPython3 = true;
        withRuby = false;

        initLua =
          # lua
          ''require("config")'';
      };

      home.packages = with nvimPkgs; [
        devenv
        ripgrep
        nodejs

        # LSP
        tree-sitter
        lua-language-server
        svelte-language-server
        neovim-node-client
        typescript
        typescript-language-server
        eslint
        eslint_d
        emmet-language-server
        nixd
        vale-ls
        ltex-ls-plus
        vscode-langservers-extracted
        tailwindcss-language-server

        # Formatter
        stylua
        codespell
        prettierd
        fixjson

        # dotnet
        (with dotnetCorePackages;
          combinePackages [
            sdk_8_0
            sdk_10_0
          ])
        dotnet-ef
        csharpier
      ];

      xdg.configFile = {
        "nvim/lua" = {
          recursive = true;
          source = ./lua;
        };
        "nvim/snippets" = {
          recursive = true;
          source = ./snippets;
        };
      };

      programs.direnv.enable = true;

      home.sessionVariables = {
        EDITOR = "nvim";
        VISUAL = "nvim";
        SUDO_EDITOR = "nvim";
        DIRENV_LOG_FORMAT = "";
      };
    };
  };
}
