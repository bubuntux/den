{
  self,
  ...
}:
{
  # Home Manager module for GTK/Qt theming
  flake.modules = {
    homeManager.theme =
      { pkgs, ... }:
      let
        kvantumTheme = pkgs.catppuccin-kvantum.override {
          accent = "blue";
          variant = "mocha";
        };
      in
      {
        key = "den:homeManager.theme";
        # GTK theme
        gtk = {
          enable = true;
          theme = {
            package = pkgs.gnome-themes-extra;
            name = "Adwaita-dark";
          };
          iconTheme = {
            package = pkgs.adwaita-icon-theme;
            name = "Adwaita";
          };
          gtk4.extraConfig = {
            gtk-application-prefer-dark-theme = true;
          };
          gtk4.theme = null;
        };

        # Cursor theme (also configures GTK cursorTheme via gtk.enable)
        home.pointerCursor = {
          name = "Bibata-Modern-Classic";
          package = pkgs.bibata-cursors;
          size = 24;
          enable = true;
          gtk.enable = true;
        };

        # dconf settings for dark mode
        dconf = {
          enable = true;
          settings = {
            "org/gnome/desktop/interface" = {
              color-scheme = "prefer-dark";
            };
          };
        };

        # Qt theme (Kvantum + Catppuccin Mocha Blue)
        qt = {
          enable = true;
          platformTheme.name = "gtk3";
          style.name = "kvantum";
        };

        xdg.configFile = {
          "Kvantum/kvantum.kvconfig".text = ''
            [General]
            theme=catppuccin-mocha-blue
          '';
          "Kvantum/catppuccin-mocha-blue".source = "${kvantumTheme}/share/Kvantum/catppuccin-mocha-blue";
        };
      };

    # NixOS module that includes theme home module
    nixos.theme =
      { ... }:
      {
        key = "den:nixos.theme";
        home-manager.sharedModules = [ self.modules.homeManager.theme ];
      };
  };
}
