{ ... }:
{
  flake.modules.nixos.zuko =
    {
      config,
      lib,
      modulesPath,
      ...
    }:
    {
      key = "den:nixos.zuko#hardware";
      imports = [
        (modulesPath + "/installer/scan/not-detected.nix")
      ];

      # Keep the network off the boot critical path: NetworkManager-wait-online
      # sat on it, adding ~4s. Nothing on zuko needs the network before the
      # graphical session -- ntpd-rs / geoclue simply retry once the link is up.
      systemd.services.NetworkManager-wait-online.enable = false;

      # Active-backup bond over the WD19TB dock Ethernet (primary) and Wi-Fi
      # (backup), sharing the Wi-Fi MAC so the AP accepts frames and TCP/SSH
      # connections survive plugging/unplugging the dock.
      networking.networkmanager.ensureProfiles.profiles = {
        home-bond = {
          connection = {
            id = "home-bond";
            type = "bond";
            interface-name = "bond0";
            autoconnect-ports = "1";
          };
          ethernet.cloned-mac-address = "44:38:E8:DD:E6:BD";
          bond = {
            mode = "active-backup";
            miimon = "100";
            primary = "enp6s0u2u4";
            fail_over_mac = "none";
            num_grat_arp = "3";
          };
          ipv4.method = "auto";
          ipv6 = {
            addr-gen-mode = "default";
            method = "auto";
          };
        };

        home-bond-eth = {
          connection = {
            id = "home-bond-eth";
            type = "ethernet";
            autoconnect-priority = "10";
            controller = "bond0";
            port-type = "bond";
          };
          ethernet.mac-address = "D0:C1:B5:58:A5:C2";
          bond-port.prio = "100";
        };

        home-wifi = {
          connection = {
            id = lib.mkForce "home-bond-wifi";
            controller = "bond0";
            port-type = "bond";
          };
          bond-port.prio = "10";
        };
      };

      boot.initrd.availableKernelModules = [
        "xhci_pci"
        "thunderbolt"
        "nvme"
        "usbhid"
        "rtsx_pci_sdmmc"
      ];
      boot.initrd.kernelModules = [ ];
      # Preload the FAT/NLS modules the vfat /boot (ESP) mount needs. Without
      # this the kernel auto-loads them mid-mount, and that request stalls
      # ~11s behind nvidia_uvm's slow init (kernel serializes module loading),
      # showing as a "A start job is running for /boot" hang every boot.
      boot.kernelModules = [
        "kvm-intel"
        "vfat"
        "nls_cp437"
        "nls_iso8859-1"
      ];
      boot.extraModulePackages = [ ];

      fileSystems."/" = {
        device = "/dev/disk/by-uuid/1981375b-540a-4a5a-8c10-9f044b4ea6c8";
        fsType = "ext4";
        # Skip atime writes and coalesce mtime/ctime updates in memory to reduce NVMe wear.
        options = [
          "noatime"
          "lazytime"
        ];
      };

      boot.initrd.luks.devices = {
        "luks-3a9aee91-3370-453d-b32c-c28235011fd8" = {
          device = "/dev/disk/by-uuid/3a9aee91-3370-453d-b32c-c28235011fd8";
          allowDiscards = true;
          # Bypass dm-crypt's internal read/write workqueues for lower NVMe 4K latency.
          bypassWorkqueues = true;
          crypttabExtraOpts = [ "tpm2-device=auto" ];
        };
        "luks-cd021106-a3fc-44f9-b291-2bf9eb1ed614" = {
          device = "/dev/disk/by-uuid/cd021106-a3fc-44f9-b291-2bf9eb1ed614";
          bypassWorkqueues = true;
          crypttabExtraOpts = [ "tpm2-device=auto" ];
        };
      };

      # Keep build/temp churn off the encrypted NVMe (defaults to 50% of 62 GiB RAM).
      boot.tmp.useTmpfs = true;

      fileSystems."/boot" = {
        device = "/dev/disk/by-uuid/29B5-9AC3";
        fsType = "vfat";
        options = [
          "fmask=0077"
          "dmask=0077"
        ];
      };

      swapDevices = [
        { device = "/dev/disk/by-uuid/571a575d-451d-4706-b5fa-c0cf596bff9d"; }
      ];

      boot.kernelParams = [
        "zswap.enabled=1"
        "zswap.compressor=zstd"
      ];

      nixpkgs.hostPlatform = lib.mkDefault "x86_64-linux";
      hardware.cpu.intel.updateMicrocode = lib.mkDefault config.hardware.enableRedistributableFirmware;
      hardware.keyboard.zsa.enable = true;
      hardware.intel-gpu-tools.enable = true;
    };
}
