{
  inputs,
  self,
  ...
}:
{
  flake.nixosConfigurations.zuko = inputs.nixpkgs.lib.nixosSystem {
    specialArgs = { inherit self inputs; };
    system = "x86_64-linux";
    modules = [ self.modules.nixos.zuko ];
  };

  # Host identity and the roles it plays. Hardware and display layout are
  # separate fragments of this same module name (hardware.nix, monitors.nix) --
  # flake.modules merges them into one imports list, so each fragment gets its
  # own `key`.
  flake.modules.nixos.zuko =
    { config, ... }:
    {
      key = "den:nixos.zuko#host";
      imports = with self.modules.nixos; [
        profile-workstation
        profile-gaming
        dell-precision-5690
        droidcam
        cachix-push
        immich-ml
      ];

      networking.hostName = "zuko";
      system.stateVersion = "25.11";

      den.desktop.loginManager = "greetd";
      services.displayManager.defaultSession = "sway";

      programs.nh.flake = "/etc/nixos";

      sops.secrets.home_vpn_private_key = {
        sopsFile = "${self}/secrets/zuko.yaml";
      };

      sops.secrets.home_vpn_preshared_key = {
        sopsFile = "${self}/secrets/zuko.yaml";
      };

      sops.secrets.home_vpn_endpoint = {
        sopsFile = "${self}/secrets/zuko.yaml";
      };

      sops.templates."home-vpn-env" = {
        content = ''
          home_vpn_private_key=${config.sops.placeholder.home_vpn_private_key}
          home_vpn_preshared_key=${config.sops.placeholder.home_vpn_preshared_key}
          home_vpn_endpoint=${config.sops.placeholder.home_vpn_endpoint}
        '';
        restartUnits = [ "NetworkManager-ensure-profiles.service" ];
      };

      networking.networkmanager.ensureProfiles = {
        environmentFiles = [
          config.sops.templates."home-vpn-env".path
        ];

        profiles.home-vpn = {
          connection = {
            id = "home-vpn";
            type = "wireguard";
            interface-name = "home-vpn";
            autoconnect = false;
          };
          wireguard = {
            private-key = "$home_vpn_private_key";
            private-key-flags = 0;
          };
          "wireguard-peer.+W+taEkEYp9soYsrEbcK4lQEHToE1cwDKry4zjpN0XU=" = {
            endpoint = "$home_vpn_endpoint";
            preshared-key = "$home_vpn_preshared_key";
            preshared-key-flags = 0;
            allowed-ips = "0.0.0.0/0;";
          };
          ipv4 = {
            address1 = "192.168.2.2/32";
            dns = "192.168.2.1;";
            dns-priority = -1;
            dns-search = "~.;";
            method = "manual";
          };
          ipv6 = {
            method = "disabled";
          };
        };
      };

      boot.kernel.sysctl = {
        # 62 GiB RAM workstation: avoid premature swap and retain dentry/inode cache longer.
        "vm.swappiness" = 10;
        "vm.vfs_cache_pressure" = 50;
      };
    };
}
