# Nord color scheme; apply early to avoid flashing an unstyled UI.
{
  local.nvim.plugins.nord = {
    package = "nord-nvim";
    lua =
      # lua
      ''
        {
          "nord.nvim",
          priority = 1000,
          after = function()
            vim.o.background = "dark"
            -- Windows ConPTY strips undercurls on the usual WSL terminal path.
            -- Keep Nord's colors, but use plain underlines only inside WSL.
            if vim.env.WSL_DISTRO_NAME or vim.env.WSL_INTEROP then
              local function diagnostic_underlines()
                for _, severity in ipairs({ "Error", "Warn", "Info", "Hint" }) do
                  local name = "DiagnosticUnderline" .. severity
                  local highlight = vim.api.nvim_get_hl(0, { name = name, link = false })
                  highlight.undercurl = nil
                  highlight.underline = true
                  vim.api.nvim_set_hl(0, name, highlight)
                end
              end
              local group = vim.api.nvim_create_augroup("WslDiagnosticUnderlines", { clear = true })
              vim.api.nvim_create_autocmd("ColorScheme", {
                group = group,
                callback = diagnostic_underlines,
              })
            end
            vim.cmd.colorscheme("nord")
          end,
        }
      '';
  };
}
