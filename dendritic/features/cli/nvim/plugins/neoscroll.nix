# Animate scrolling and viewport movement; install mappings after the UI starts.
{
  local.nvim.plugins.neoscroll = {
    package = "neoscroll-nvim";
    lua =
      # lua
      ''
        {
          "neoscroll.nvim",
          event = "DeferredUIEnter",
          main = "neoscroll",
          opts = {
            -- Keep smooth scrolling without overriding Colemak Ctrl+E pane navigation.
            mappings = { "<C-u>", "<C-d>", "<C-b>", "<C-f>", "<C-y>", "zt", "zz", "zb" },
          },
        }
      '';
  };
}
