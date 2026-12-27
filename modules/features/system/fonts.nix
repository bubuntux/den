let
  fontPackages =
    pkgs: with pkgs; [
      liberation_ttf
      noto-fonts
      noto-fonts-color-emoji
      roboto
      nerd-fonts.symbols-only
      nerd-fonts.hack
      nerd-fonts.jetbrains-mono
    ];
in
{
  flake.modules = {
    nixos.fonts =
      { pkgs, ... }:
      {
        key = "den:nixos.fonts";
        fonts = {
          fontDir.enable = true;
          packages = fontPackages pkgs;
          fontconfig.subpixel.rgba = "rgb";
          fontconfig.defaultFonts = {
            monospace = [
              "JetBrainsMono Nerd Font"
              "Hack Nerd Font Mono"
            ];
            sansSerif = [
              "Roboto"
              "Noto Sans"
            ];
            serif = [
              "Noto Serif"
            ];
          };
        };
      };

    homeManager.fonts =
      { pkgs, ... }:
      {
        key = "den:homeManager.fonts";
        fonts.fontconfig.enable = true;
        home.packages = fontPackages pkgs;
      };
  };
}
