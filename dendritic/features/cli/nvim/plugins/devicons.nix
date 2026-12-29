# File-type icons for statuslines and pickers; load when a consumer requires them.
{
  # Avoid vim.F.if_nil warnings; remove this pin once nvim-nixpkgs (flake copy of nixos-unstable) ships the vim.nonnil fix (v0.101.1 includes it).
  flake-file.inputs.nvim-web-devicons = {
    url = "github:nvim-tree/nvim-web-devicons/nvim-web-devicons-v0.101.1";
    flake = false;
  };
  local.nvim.plugins.devicons = {
    input = "nvim-web-devicons";
    lua =
      # lua
      ''
        { "nvim-web-devicons", on_require = "nvim-web-devicons" }
      '';
  };
}
