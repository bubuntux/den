{ ... }:
{
  flake.modules.homeManager.devenv = {
    key = "den:homeManager.devenv";

    programs.devenv = {
      enable = true;
      enableBashIntegration = true;
      enableZshIntegration = true;
    };
  };
}
