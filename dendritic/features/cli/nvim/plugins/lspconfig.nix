# Language-server definitions and shared LSP configuration.
# Initialize at startup so the first FileType event can attach servers.
{
  local.nvim.plugins.lspconfig = {
    package = "nvim-lspconfig";
    # ESLint and other server definitions still use deprecated flat URI helpers.
    # Remove once nvim-nixpkgs ships lspconfig with the new vim.uri.* APIs.
    overrideAttrs = old: {
      postPatch =
        (old.postPatch or "")
        + ''
          substituteInPlace $(grep -rlF 'vim.uri_from_fname' lsp lua) \
            --replace-fail 'vim.uri_from_fname' 'vim.uri.from_fname'
          substituteInPlace $(grep -rlF 'vim.uri_to_fname' lsp lua) \
            --replace-fail 'vim.uri_to_fname' 'vim.uri.to_fname'
          substituteInPlace $(grep -rlF 'vim.uri_to_bufnr' lsp lua) \
            --replace-fail 'vim.uri_to_bufnr' 'vim.uri.to_buf'
          substituteInPlace $(grep -rlF 'vim.uri_from_bufnr' lsp lua) \
            --replace-fail 'vim.uri_from_bufnr' 'vim.uri.from_buf'
        '';
    };
    lua =
      # lua
      ''
        {
          "nvim-lspconfig",
          priority = 60, -- Register servers before the first FileType event.
          after = function()
            require("config.lsp")
          end,
        }
      '';
  };
}
