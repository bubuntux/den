{ self, ... }:
{
  flake.modules.nixos.flaresolverr =
    { pkgs, ... }:
    let
      port = 8191;
    in
    {
      key = "den:nixos.flaresolverr";
      imports = [ self.modules.nixos.media-registry ];

      services.flaresolverr = {
        enable = true;
        package = pkgs.unstable.flaresolverr;
        inherit port;
      };

      den.media.services.flaresolverr = {
        inherit port;
        user = null;
        mediaGroup = false;
        requiresMounts = [ ];
        proxy = false;
        resources = {
          memoryHigh = "8%";
          memoryMax = "12%";
          cpuWeight = 50;
          ioWeight = 50;
          cpuQuota = "200%";
        };
      };
    };
}
