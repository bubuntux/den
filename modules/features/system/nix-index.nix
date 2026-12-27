{ inputs, ... }:
{
  flake-file.inputs.nix-index-database = {
    url = "github:nix-community/nix-index-database";
    inputs.nixpkgs.follows = "nixpkgs";
  };

  flake.modules = {
    nixos.nix-index = {
      key = "den:nixos.nix-index";
      imports = [ inputs.nix-index-database.nixosModules.default ];
      programs.nix-index-database.comma.enable = true;
    };

    homeManager.nix-index =
      {
        osConfig ? null,
        ...
      }:
      let
        standalone = !(osConfig.programs.nix-index.enable or false);
      in
      {
        key = "den:homeManager.nix-index";
        imports = [ inputs.nix-index-database.homeModules.default ];

        # Yield to NixOS when `nixos.nix-index` is active; upstream's HM module
        # defaults `programs.nix-index.enable` to true.
        programs.nix-index.enable = standalone;
        programs.nix-index-database.comma.enable = standalone;
      };
  };
}
