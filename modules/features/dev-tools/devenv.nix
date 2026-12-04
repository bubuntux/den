{ ... }:
{
  flake.modules.homeManager.devenv =
    { pkgs, ... }:
    {
      key = "den:homeManager.devenv";

      programs.devenv = {
        enable = true;
        enableBashIntegration = true;
        enableZshIntegration = true;

        # devenv cuts releases far faster than the stable channel picks them up.
        package = pkgs.unstable.devenv;
      };
    };
}
