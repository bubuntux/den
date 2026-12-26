{ inputs, self, ... }:
{
  flake-file.inputs.nixos-hardware.url = "github:nixos/nixos-hardware";

  flake.modules.nixos.profile-laptop =
    { pkgs, ... }:
    {
      key = "den:nixos.profile-laptop";
      imports = [
        self.modules.nixos.audio
        self.modules.nixos.bluetooth
        self.modules.nixos.avahi
        self.modules.nixos.printing
        self.modules.nixos.wifi-home
        self.modules.nixos.bundle-host
        # Battery/AC profile switching -- a laptop concern, not a sway one.
        self.modules.nixos.power-profile-auto
        self.modules.nixos.scx
        inputs.nixos-hardware.nixosModules.common-pc-laptop
        inputs.nixos-hardware.nixosModules.common-pc-laptop-ssd
      ];

      environment.systemPackages = [
        # Backlight control (programs.light was removed from nixpkgs)
        pkgs.brightnessctl
        # Interactive battery viewer
        pkgs.batmon
        pkgs.powertop
      ];

      # Power management
      powerManagement.enable = true;
      services.power-profiles-daemon.enable = true;
      networking.networkmanager.wifi.powersave = true;
      boot.kernel.sysctl."kernel.nmi_watchdog" = 0;
      services.udev.extraRules = ''
        ACTION=="add", SUBSYSTEM=="pci", TEST=="power/control", ATTR{power/control}="auto"
      '';
    };
}
