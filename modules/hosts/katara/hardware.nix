{ ... }:
{
  flake.modules.nixos.katara =
    {
      config,
      lib,
      modulesPath,
      ...
    }:
    {
      key = "den:nixos.katara#hardware";
      # Enable firmware updates
      services.fwupd.enable = true;

      imports = [
        (modulesPath + "/installer/scan/not-detected.nix")
      ];

      boot.initrd.availableKernelModules = [
        "nvme"
        "xhci_pci"
        "usb_storage"
        "sd_mod"
      ];
      boot.initrd.kernelModules = [ ];
      boot.kernelModules = [ "kvm-amd" ];
      boot.extraModulePackages = [ ];

      fileSystems."/" = {
        device = "/dev/disk/by-uuid/1f24fa25-4b1e-4433-a643-0a585c1a5134";
        fsType = "ext4";
        # Skip atime writes and coalesce mtime/ctime updates in memory to reduce SSD wear.
        options = [
          "noatime"
          "lazytime"
        ];
      };

      boot.tmp.useTmpfs = true;

      fileSystems."/boot" = {
        device = "/dev/disk/by-uuid/55CA-E94B";
        fsType = "vfat";
        options = [
          "fmask=0077"
          "dmask=0077"
        ];
      };

      swapDevices = [
        { device = "/dev/disk/by-uuid/e6ec01aa-d7a0-4623-96fe-a6d9606dd1fc"; }
      ];

      zramSwap = {
        enable = true;
        algorithm = "zstd";
        memoryPercent = 50;
        priority = 100;
      };

      hardware.cpu.amd.updateMicrocode = lib.mkDefault config.hardware.enableRedistributableFirmware;
    };
}
