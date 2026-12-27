{
  config,
  self,
  inputs,
  lib,
  ...
}:
let
  unstablePkgs = lib.genAttrs config.systems (
    system:
    import inputs.nixpkgs-unstable {
      inherit system;
      config.allowUnfree = true;
    }
  );

  users = [
    "root"
    "@wheel"
  ];

  commonSettings = {
    warn-dirty = false;
    http-connections = 50;
    builders-use-substitutes = true;
    experimental-features = [
      "flakes"
      "nix-command"
      "pipe-operators"
    ];
    substituters = [
      "https://cache.nixos.org"
      "https://den.cachix.org"
      "https://devenv.cachix.org"
      "https://nix-community.cachix.org"
      "https://cache.numtide.com"
    ];
    extra-trusted-public-keys = [
      "den.cachix.org-1:1/SPrWvkgbW6kD/tfSN/a7WkoVajMEw1znID8ja+Z1M="
      "devenv.cachix.org-1:w1cLUi8dv3hnoSPGAuibQv+f9TZLr+cv0M+/mB6Sto4="
      "nix-community.cachix.org-1:mB9FSh9qf2dCimDSUo8Zy7bkq5CX+/rkCWyvRCYg3Fs="
      "niks3.numtide.com-1:DTx8wZduET09hRmMtKdQDxNNthLQETkc/yaX7M4qK0g="
    ];
  };

  commonGc = {
    automatic = false; # GC is handled by nh clean
    dates = "weekly";
    options = "--delete-older-than 28d";
  };
in
{
  flake.overlays.unstable = _final: prev: {
    unstable = unstablePkgs.${prev.stdenv.hostPlatform.system};
  };

  flake.modules = {
    nixos.nix = {
      key = "den:nixos.nix";
      home-manager.sharedModules = [ self.modules.homeManager.nix ];
      nixpkgs.overlays = [ self.overlays.unstable ];
      nixpkgs.config.allowUnfree = true;
      nix = {
        channel.enable = false;
        registry.nixpkgs.flake = inputs.nixpkgs;
        nixPath = [ "nixpkgs=flake:nixpkgs" ];
        settings = commonSettings // {
          log-lines = 20;
          download-buffer-size = 268435456;
          min-free = 5 * 1024 * 1024 * 1024;
          max-free = 20 * 1024 * 1024 * 1024;
          trusted-users = users;
          allowed-users = users;
        };
        optimise = {
          automatic = true;
          dates = [ "weekly" ];
        };
        gc = commonGc;
      };
    };

    homeManager.nix =
      { lib, pkgs, ... }:
      {
        key = "den:homeManager.nix";
        nix.package = lib.mkDefault pkgs.nix;
        nix = {
          settings = commonSettings;
          gc = commonGc;
        };

        # Allow unfree packages for ad-hoc nix commands (nix-shell, nix-env, etc.)
        xdg.configFile."nixpkgs/config.nix".text = "{ allowUnfree = true; }";
      };
  };
}
