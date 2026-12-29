{ self, ... }:
{
  flake.modules = {
    homeManager.user-leo = {
      key = "den:homeManager.user-leo";
      imports = [ self.modules.homeManager.firefox ];

      den.firefox = {
        profileName = "Leo";
        blockSets = [
          {
            setName = "YouTube";
            sites = [
              "youtube.com"
              "youtu.be"
              "youtubekids.com"
              "youtube-nocookie.com"
            ];
            times = "0000-2400";
            allowOverride = false;
          }
          {
            setName = "Daily budget";
            sites = [ "*" ];
            limitMins = "120";
            limitPeriod = "86400";
            allowOverride = false;
          }
        ];
      };
    };

    nixos.user-leo = {
      key = "den:nixos.user-leo";
      users.users.leo = {
        isNormalUser = true;
        description = "Leo";
        # Empty hash allows local GDM/TTY login without a password while keeping
        # SSH and su/sudo blocked.
        hashedPassword = "";
        extraGroups = [ "networkmanager" ];
      };
      home-manager.users.leo = {
        imports = [ self.modules.homeManager.user-leo ];
      };
    };
  };
}
