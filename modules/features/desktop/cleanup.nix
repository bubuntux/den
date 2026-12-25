{
  flake.modules.homeManager.cleanup =
    { lib, pkgs, ... }:
    {
      key = "den:homeManager.cleanup";

      home.packages = [ pkgs.trash-cli ];

      systemd.user.services.trash-empty = {
        Unit.Description = "Empty trash older than 30 days";
        Service = {
          Type = "oneshot";
          ExecStart = "${lib.getExe' pkgs.trash-cli "trash-empty"} -f 30";
        };
      };

      systemd.user.timers.trash-empty = {
        Unit.Description = "Daily trash cleanup";
        Timer = {
          OnCalendar = "daily";
          Persistent = true;
          RandomizedDelaySec = "15min";
        };
        Install.WantedBy = [ "timers.target" ];
      };

      systemd.user.tmpfiles.rules = [
        "e %h/Downloads - - - 30d"
        "e %h/.cache/thumbnails - - - 30d"
      ];
    };
}
