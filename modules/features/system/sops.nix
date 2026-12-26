{ inputs, self, ... }:
{

  flake-file.inputs.sops-nix.url = "github:Mic92/sops-nix";
  flake-file.inputs.sops-nix.inputs.nixpkgs.follows = "nixpkgs";

  flake.modules = {
    nixos.sops = {
      key = "den:nixos.sops";
      imports = [ inputs.sops-nix.nixosModules.sops ];
      sops.age.keyFile = "/var/lib/sops-nix/key.txt";
      sops.age.sshKeyPaths = [ ];
      home-manager.sharedModules = [ self.modules.homeManager.sops ];
    };

    homeManager.sops = {
      key = "den:homeManager.sops";
      imports = [ inputs.sops-nix.homeManagerModules.sops ];
    };

  };
}
