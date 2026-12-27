{ self, inputs, ... }:
let
  nvimMimeTypes = [
    # Plain text & docs
    "text/plain"
    "text/markdown"
    "text/x-markdown"
    "text/x-rst"
    "text/x-readme"
    "text/x-log"
    "text/x-diff"
    "text/x-patch"
    "text/csv"

    # Config & structured data
    "application/json"
    "application/toml"
    "application/x-yaml"
    "text/yaml"
    "application/xml"
    "text/xml"
    "text/x-ini"

    # Scripts & source code
    "application/x-shellscript"
    "text/x-shellscript"
    "text/x-nix"
    "text/x-rust"
    "text/x-go"
    "text/x-java"
    "text/x-kotlin"
    "text/x-groovy"
    "text/x-dockerfile"
    "text/x-python"
    "text/x-csrc"
    "text/x-chdr"
    "text/x-c++src"
    "text/x-c++hdr"
    "text/x-makefile"
    "text/css"
    "text/javascript"
    "application/javascript"
    "application/typescript"
    "application/sql"
    "text/x-sql"
  ];

  nvimDefaults = builtins.listToAttrs (
    map (m: {
      name = m;
      value = "nvim.desktop";
    }) nvimMimeTypes
  );
in
{
  flake-file.inputs.nixvim = {
    url = "github:nix-community/nixvim/nixos-26.11";
    inputs.nixpkgs.follows = "nixpkgs";
  };

  perSystem =
    { pkgs, system, ... }:
    {
      packages.neovim = inputs.nixvim.legacyPackages.${system}.makeNixvimWithModule {
        inherit pkgs;
        module = self.modules.nixvim.neovim;
      };
    };

  flake.modules.homeManager.neovim = {
    key = "den:homeManager.neovim#core";
    imports = [ inputs.nixvim.homeModules.nixvim ];

    programs.nixvim = {
      enable = true;
      imports = [ self.modules.nixvim.neovim ];
    };

    xdg.mimeApps.defaultApplications = nvimDefaults;

    home.sessionVariables = {
      EDITOR = "nvim";
      VISUAL = "nvim";
    };

    home.shellAliases = {
      v = "nvim";
      vi = "nvim";
      vim = "nvim";
      nv = "nvim";
    };
  };
}
