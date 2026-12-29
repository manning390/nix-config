# Expand snippets and navigate placeholders; load with completion or snippet mappings.
{
  local.nvim.plugins.luasnip = {
    package = "luasnip";
    # Snippet loading also triggers vim.F.if_nil warnings on Neovim nightlies.
    # Remove once nvim-nixpkgs ships LuaSnip with the vim.nonnil fix.
    overrideAttrs = old: {
      postPatch = (old.postPatch or "") + ''
        substituteInPlace \
          lua/luasnip/extras/_treesitter.lua \
          lua/luasnip/util/auto_table.lua \
          lua/luasnip/loaders/from_vscode.lua \
          lua/luasnip/loaders/util.lua \
          lua/luasnip/loaders/fs_watchers.lua \
          lua/luasnip/init.lua \
          lua/luasnip/nodes/snippet.lua \
          --replace-fail 'vim.F.if_nil' 'vim.nonnil'
      '';
    };
    lua =
      # lua
      ''
        {
          "luasnip",
          on_require = "luasnip",
          dep_of = "nvim-cmp",
          after = function()
            require("config.snippets")
          end,
        }
      '';
  };
}
