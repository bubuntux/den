{ inputs, self, ... }:
{

  flake-file.inputs.sops-nix.url = "github:Mic92/sops-nix";
  flake-file.inputs.sops-nix.inputs.nixpkgs.follows = "nixpkgs";

  flake.modules = {
    nixos.sops =
      { lib, ... }:
      {
        key = "den:nixos.sops";
        imports = [ inputs.sops-nix.nixosModules.sops ];
        sops.age.keyFile = "/var/lib/sops-nix/key.txt";
        sops.age.sshKeyPaths = [ ];
        home-manager.sharedModules = [ self.modules.homeManager.sops ];

        # VM builds don't have a host key in /var/lib/sops-nix, so out-of-the-box
        # they can't decrypt anything. The host-vm wrapper in
        # modules/core/host-vm.nix exposes the invoking user's ~/.config/sops/age
        # as a 9p share with tag `user-sops`; here we mount it inside the VM and
        # point sops at it so secrets encrypted to the developer's age key decrypt.
        virtualisation.vmVariant = {
          # virtualisation.fileSystems is the VM-scoped twin of fileSystems —
          # it's where qemu-vm.nix expects per-VM mounts (this is also what
          # virtualisation.sharedDirectories writes to under the hood).
          virtualisation.fileSystems."/run/host-sops" = {
            device = "user-sops";
            fsType = "9p";
            neededForBoot = true;
            options = [
              "trans=virtio"
              "version=9p2000.L"
              "ro"
              "msize=65536"
              "nofail"
            ];
          };
          sops.age.keyFile = lib.mkForce "/run/host-sops/keys.txt";
        };
      };

    homeManager.sops = {
      key = "den:homeManager.sops";
      imports = [ inputs.sops-nix.homeManagerModules.sops ];
    };

  };
}
