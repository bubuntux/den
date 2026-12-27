{ self, ... }:
{
  # Container-safe foundation: no bootloader, no networking, no secrets. The
  # machine-only additions live in bundles/host.nix as bundle-host.
  flake.modules = {
    nixos.bundle-base = {
      key = "den:nixos.bundle-base";
      imports = with self.modules.nixos; [
        fonts
        home-manager
        locale
        nh
        nix
      ];

      # Root's HOME is not the one ghostty's ssh-terminfo wrote into -- see
      # AGENTS.md, "Choosing a terminal".
      environment.enableAllTerminfo = true;

      # ssh rides the NixOS side so it reaches every user on a real machine but
      # not the standalone Home Manager configs, where ~/.ssh/config is the
      # host distro's to manage.
      home-manager.sharedModules = with self.modules.homeManager; [
        bundle-base
        ssh
      ];
    };

    homeManager.bundle-base =
      { pkgs, ... }:
      {
        key = "den:homeManager.bundle-base";
        imports = with self.modules.homeManager; [
          home-manager
          git
          neovim
          nh
        ];

        home.packages = self.lib.supportedPackages pkgs (
          with pkgs;
          [
            # Process & system monitoring
            bottom
            htop
            procs
            dust
            (self.lib.nvtop pkgs)
            pv

            # Request/parsers & text
            xh
            jq
            yq-go
            sd

            # Coreutils (Rust, user PATH only)
            uutils-coreutils-noprefix

            # Archives
            ouch
            p7zip
            rar
            unzip
            xz
            zip
          ]
        );

        home.shellAliases = {
          http = "xh";
          https = "xhs";
        };

        programs = {
          bash.enable = true;
          bat.enable = true;

          direnv = {
            enable = true;
            silent = true;
            nix-direnv.enable = true;
          };

          eza.enable = true;

          screen = {
            enable = true;
            screenrc = ''
              startup_message off
              defscrollback 10000
              altscreen on
              truecolor on
              vbell off
              hardstatus alwayslastline "%-w%{+b}%n %t%{-}%+w%=%H  %Y-%m-%d %c"
            '';
          };

          starship.enable = true;

          yazi = {
            enable = true;
            shellWrapperName = "ranger";
          };
        };
      };

  };
}
