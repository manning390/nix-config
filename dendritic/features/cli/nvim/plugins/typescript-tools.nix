# TypeScript/JavaScript language-server integration and editor actions.
# Load only for JavaScript and TypeScript filetypes.
{
  local.nvim.plugins.typescript-tools = {
    package = "typescript-tools-nvim";
    # Neovim nightlies deprecated the flat URI helpers in favor of vim.uri.*.
    # Remove once nvim-nixpkgs ships typescript-tools with the new URI APIs.
    overrideAttrs = old: {
      postPatch =
        (old.postPatch or "")
        + ''
          substituteInPlace $(grep -rlF 'vim.uri_from_fname' lua/typescript-tools) \
            --replace-fail 'vim.uri_from_fname' 'vim.uri.from_fname'
          substituteInPlace $(grep -rlF 'vim.uri_to_fname' lua/typescript-tools) \
            --replace-fail 'vim.uri_to_fname' 'vim.uri.to_fname'
          substituteInPlace $(grep -rlF 'vim.uri_to_bufnr' lua/typescript-tools) \
            --replace-fail 'vim.uri_to_bufnr' 'vim.uri.to_buf'
          substituteInPlace $(grep -rlF 'vim.uri_from_bufnr' lua/typescript-tools) \
            --replace-fail 'vim.uri_from_bufnr' 'vim.uri.from_buf'
        '';
    };
    lua =
      # lua
      ''
        {
          "typescript-tools.nvim",
          ft = { "javascript", "javascriptreact", "typescript", "typescriptreact" },
          main = "typescript-tools",
          opts = {},
        }
      '';
  };
}
