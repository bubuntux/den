{
  inputs,
  self,
  ...
}:
{
  flake-file.inputs.stylix = {
    url = "github:nix-community/stylix/release-26.11";
    inputs.nixpkgs.follows = "nixpkgs";
  };

  # System-wide theming via Stylix (Catppuccin Mocha).
  # stylix.nixosModules.stylix automatically injects its Home Manager module
  # and propagates colors, fonts, cursor, and opacity to every user.
  flake.modules = {
    homeManager.theme =
      { config, lib, ... }:
      {
        key = "den:homeManager.theme";

        stylix.targets = {
          # Keep custom Waybar CSS (colors are still driven by config.lib.stylix.colors).
          waybar.enable = false;
          # Firefox follows GTK/dconf dark; Stylix's target requires explicit profileNames.
          firefox.enable = false;
          # Neovim keeps its own onedark theme so standalone packages.neovim matches.
          nixvim.enable = false;
        };

        # Keep mako at stylix.fonts.sizes.popups while giving fuzzel a larger font.
        programs.fuzzel.settings.main.font = lib.mkForce "${config.stylix.fonts.sansSerif.name}:size=16";

        # Under Catppuccin Mocha, Stylix's default base0B (green) split indicator
        # clashes across all window states; override for this scheme only so
        # other themes keep their default mapping.
        wayland.windowManager.sway.config.colors =
          lib.mkIf (config.lib.stylix.colors.slug == "catppuccin-mocha")
            (
              let
                c = config.lib.stylix.colors.withHashtag;
              in
              {
                focused.indicator = lib.mkForce c.base0E;
                focusedInactive.indicator = lib.mkForce c.base03;
                unfocused.indicator = lib.mkForce c.base03;
                placeholder.indicator = lib.mkForce c.base03;
                urgent.indicator = lib.mkForce c.base08;
              }
            );
      };

    nixos.theme =
      { pkgs, ... }:
      {
        key = "den:nixos.theme";
        imports = [ inputs.stylix.nixosModules.stylix ];

        stylix = {
          enable = true;
          polarity = "dark";
          base16Scheme = "${pkgs.base16-schemes}/share/themes/catppuccin-mocha.yaml";
          image = pkgs.nixos-artwork.wallpapers.binary-black.gnomeFilePath;

          cursor = {
            package = pkgs.bibata-cursors;
            name = "Bibata-Modern-Classic";
            size = 24;
          };

          icons = {
            enable = true;
            # Upstream runs gtk-update-icon-cache in installPhase, but gtk3's
            # fixup hook deletes icon-theme.cache unless dontDropIconThemeCache
            # is set -- causing ~1.7s GTK4/Ghostty cold-start stalls walking
            # ~150k Papirus icon files.
            package =
              (pkgs.catppuccin-papirus-folders.override {
                flavor = "mocha";
                accent = "blue";
              }).overrideAttrs
                {
                  dontDropIconThemeCache = true;
                };
            dark = "Papirus-Dark";
            light = "Papirus-Light";
          };

          fonts = {
            monospace = {
              package = pkgs.nerd-fonts.hack;
              name = "Hack Nerd Font Mono";
            };
            sansSerif = {
              package = pkgs.roboto;
              name = "Roboto";
            };
            serif = {
              package = pkgs.noto-fonts;
              name = "Noto Serif";
            };
            emoji = {
              package = pkgs.noto-fonts-color-emoji;
              name = "Noto Color Emoji";
            };
            sizes = {
              terminal = 12;
              applications = 11;
              popups = 11;
            };
          };

          opacity = {
            terminal = 0.9;
            popups = 0.92;
          };
        };

        home-manager.sharedModules = [ self.modules.homeManager.theme ];
      };
  };
}
