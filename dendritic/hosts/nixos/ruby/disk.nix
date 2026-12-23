{inputs, ...}: {
  flake.modules.nixos.disk-ruby = {
    imports = [inputs.disko.nixosModules.disko];
    disko.devices = {
      disk = {
        nvme0 = {
          type = "disk";
          device = "/dev/nvme0n1";
          content = {
            type = "gpt";
            partitions = {
              ESP = {
                size = "512M";
                type = "EF00";
                content = {
                  type = "filesystem";
                  format = "vfat";
                  mountpoint = "/boot";
                };
              };
              nix-store = {
                size = "100G";
                content = {
                  type = "filesystem";
                  format = "btrfs";
                  mountpoint = "/nix";
                };
              };
              root = {
                size = "100G";
                content = {
                  type = "filesystem";
                  format = "ext4";
                  mountpoint = "/";
                };
              };
              home = {
                size = "100%";
                content = {
                  type = "filesystem";
                  format = "ext4";
                  mountpoint = "/home";
                };
              };
            };
          };
        };
      };
    };
  };
}
