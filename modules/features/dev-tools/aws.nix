{
  flake.modules.homeManager.aws =
    { pkgs, ... }:
    {
      key = "den:homeManager.aws";
      home.packages = [ pkgs.awscli2 ];
    };
}
