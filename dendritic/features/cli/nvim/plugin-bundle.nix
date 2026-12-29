{
  config,
  lib,
  ...
}: let
  plugins = config.local.nvim.plugins;
in {
  # Update metadata
  # Expose update metadata without evaluating host configurations or packages.
  flake.nvim.updateInputs =
    ["nvim-nixpkgs" "neovim-nightly-overlay"]
    ++ (plugins
      |> builtins.attrValues
      |> builtins.filter (plugin: plugin.enable && plugin.input != null)
      |> map (plugin: plugin.input)
      |> lib.unique);

  flake.aspects.nvim.homeManager = {
    inputs,
    osConfig,
    pkgs,
    ...
  }: let
    # Shared package set and overrides
    neovim = inputs.neovim-nightly-overlay.packages.${pkgs.stdenv.hostPlatform.system}.default;
    enabledPlugins = lib.filterAttrs (_: plugin: plugin.enable && plugin.enableFor osConfig) plugins;
    nixpkgsPlugins = lib.filterAttrs (_: plugin: builtins.isString plugin.package) enabledPlugins;

    # Patch the shared package set so dependencies cannot reintroduce originals.
    nixpkgsPluginOverrides = _: previousPlugins:
      nixpkgsPlugins
      |> builtins.attrValues
      |> map (plugin: {
        name = plugin.package;
        value = previousPlugins.${plugin.package}.overrideAttrs plugin.overrideAttrs;
      })
      |> builtins.listToAttrs;

    # Plugins/tools update independently and use the nightly editor's LuaJIT.
    nvimPkgs = import inputs.nvim-nixpkgs {
      system = pkgs.stdenv.hostPlatform.system;
      inherit (pkgs) config;
      overlays = [
        (_: _: {neovim-unwrapped = neovim;})
        (_: prev: {
          vimPlugins = prev.vimPlugins.extend nixpkgsPluginOverrides;
        })
      ];
    };
    # Plugin resolution
    declarations = builtins.attrValues enabledPlugins;
    luaSpecs =
      declarations
      |> map (plugin: plugin.lua)
      |> builtins.filter (lua: lua != "")
      |> lib.concatStringsSep ",\n";

    resolvePlugin = name: declaration:
      assert lib.assertMsg ((declaration.package != null) != (declaration.input != null))
      "Neovim plugin '${name}' must declare exactly one of package or input."; let
        dependencies = declaration.dependencies nvimPkgs;
        package =
          if declaration.input != null
          then
            nvimPkgs.vimUtils.buildVimPlugin {
              pname = declaration.input;
              version = inputs.${declaration.input}.shortRev or "locked";
              src = inputs.${declaration.input};
            }
          else if builtins.isString declaration.package
          then nvimPkgs.vimPlugins.${declaration.package}
          else declaration.package nvimPkgs;
      in {
        inherit (declaration) optional;
        plugin = package.overrideAttrs (old:
          lib.optionalAttrs (dependencies != []) {
            dependencies = (old.dependencies or []) ++ dependencies;
          }
          # String-valued packages already use the shared vimPlugins override.
          // lib.optionalAttrs (!builtins.isString declaration.package) (declaration.overrideAttrs old));
      };

    bundle = {
      packages = lib.mapAttrsToList resolvePlugin enabledPlugins;
      extraPackages = lib.concatMap (plugin: plugin.extraPackages nvimPkgs) declarations;
      runtimePaths = lib.concatMap (plugin: plugin.runtimePaths nvimPkgs) declarations;
      lua =
        # lua
        ''
          -- Generated from local.nvim.plugins; edit the individual plugin Nix modules.
          return {
            ${luaSpecs}
          }
        '';
    };
    runtimePathsLua =
      bundle.runtimePaths
      |> map toString
      |> lib.generators.toLua {};
  in {
    # Home Manager integration
    # Also supply the editor's package set to the tool list in default.nix.
    _module.args.nvimPkgs = nvimPkgs;

    programs.neovim = {
      plugins = bundle.packages;
      initLua =
        lib.mkBefore
        # lua
        ''
          for _, path in ipairs(${runtimePathsLua}) do
            vim.opt.runtimepath:prepend(path)
          end
        '';
    };
    home.packages = bundle.extraPackages;
    xdg.configFile."nvim/lua/config/plugin-specs.lua".text = bundle.lua;
  };
}
