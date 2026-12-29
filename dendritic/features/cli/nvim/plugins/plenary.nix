# Shared Lua utilities for jobs, paths, async work, and testing.
# Keep modules available on the runtime path for dependent plugins.
{
  local.nvim.plugins.plenary = {
    package = "plenary-nvim";
    optional = false;
    # Telescope triggers these deprecated calls on recent Neovim nightlies.
    # Remove once nvim-nixpkgs ships Plenary with the vim.nonnil fix.
    overrideAttrs = old: {
      postPatch = (old.postPatch or "") + ''
        substituteInPlace \
          lua/plenary/log.lua \
          lua/plenary/popup/init.lua \
          lua/plenary/window/border.lua \
          lua/plenary/benchmark/init.lua \
          --replace-fail 'vim.F.if_nil' 'vim.nonnil'
      '';
    };
  };
}
