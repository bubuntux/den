{ inputs, self, ... }:
{

  flake-file.inputs.home-manager.url = "github:nix-community/home-manager/release-26.11";
  flake-file.inputs.home-manager.inputs.nixpkgs.follows = "nixpkgs";

  imports = [
    inputs.home-manager.flakeModules.home-manager
  ];

  flake.modules = {
    nixos.home-manager =
      {
        config,
        lib,
        utils,
        ...
      }:
      {
        key = "den:nixos.home-manager";
        imports = [ inputs.home-manager.nixosModules.home-manager ];
        home-manager = {
          useGlobalPkgs = true;
          useUserPackages = true;
          backupFileExtension = "bkp";
          sharedModules = [ self.modules.homeManager.home-manager ];
        };
        # Stop dconfSettings from D-Bus-activating gvfsd-fuse at boot (no
        # XDG_RUNTIME_DIR yet -> mounts ~/.gvfs, crashes on bus close, leaves
        # a dead FUSE mount).
        systemd.services = lib.mapAttrs' (
          name: _:
          lib.nameValuePair "home-manager-${utils.escapeSystemdPath name}" {
            environment.GIO_USE_VFS = "local";
          }
        ) config.home-manager.users;
      };

    homeManager.home-manager = {
      key = "den:homeManager.home-manager";
      home.stateVersion = "25.11";
      programs.home-manager.enable = true;
      services.home-manager.autoExpire = {
        enable = true;
        frequency = "weekly";
        timestamp = "-30 days";
        store = {
          cleanup = true;
          options = "--delete-older-than 30d";
        };
      };
    };
  };
}
