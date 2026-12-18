{ self, inputs, ... }:
{
  flake.modules.nixos.profile-gaming =
    { pkgs, ... }:
    let
      # Desktop entry for Steam with gamemode
      steam-gamemode-desktop = pkgs.makeDesktopItem {
        name = "steam-gamemode";
        desktopName = "Steam (GameMode)";
        comment = "Launch Steam with GameMode enabled";
        exec = "gamemoderun steam %U";
        icon = "steam";
        categories = [ "Game" ];
        mimeTypes = [
          "x-scheme-handler/steam"
          "x-scheme-handler/steamlink"
        ];
      };

      # Restore WAYLAND_DISPLAY for gamescope when Steam unsets it for the overlay.
      steam-gamescope-wrapper = pkgs.writeShellScriptBin "gamescope" ''
        if [ -z "''${WAYLAND_DISPLAY:-}" ] && [ -n "''${STEAM_HOST_WAYLAND_DISPLAY:-}" ]; then
          export WAYLAND_DISPLAY="$STEAM_HOST_WAYLAND_DISPLAY"
        fi
        exec ${pkgs.gamescope}/bin/gamescope "$@"
      '';

      restorePowerProfile = pkgs.writeShellScript "gamemode-restore-power-profile" ''
        for ps in /sys/class/power_supply/BAT*; do
          [ -r "$ps/status" ] || continue
          if [ "$(<"$ps/status")" = "Discharging" ]; then
            exec ${pkgs.power-profiles-daemon}/bin/powerprofilesctl set power-saver
          fi
        done
        exec ${pkgs.power-profiles-daemon}/bin/powerprofilesctl set balanced
      '';
    in
    {
      key = "den:nixos.profile-gaming";
      # Steam with recommended options
      programs.steam = {
        enable = true;
        # Open firewall for Remote Play
        remotePlay.openFirewall = true;
        # Open firewall for dedicated server
        dedicatedServer.openFirewall = true;
        # Open firewall for local network game transfers
        localNetworkGameTransfers.openFirewall = true;
        # Enable protontricks for Winetricks in Proton games
        protontricks.enable = true;
        # Enable extest for Steam Input on Wayland
        extest.enable = true;
        # No render-offload command here: a host with two GPUs installs its own
        # `gpu-offload`, and Steam's FHS reaches it through the host PATH.
        # See AGENTS.md, "GPU render offload".
        extraPackages = [ steam-gamescope-wrapper ];
      };

      # Steam hardware udev rules (controllers, VR headsets)
      hardware.steam-hardware.enable = true;

      # Xbox controller support
      hardware.xpadneo.enable = true; # Xbox One wireless
      hardware.xone.enable = true; # Xbox One/Series X|S accessories

      # GameMode for performance optimization
      programs.gamemode = {
        enable = true;
        enableRenice = true;
        settings = {
          general = {
            renice = 10;
            # Leave scaling_governor at powersave so active HWP/EPP drivers
            # (intel_pstate, amd-pstate-epp) do not lock
            # energy_performance_preference (EBUSY) against powerprofilesctl.
            desiredgov = "powersave";
          };
          custom = {
            start = "${pkgs.power-profiles-daemon}/bin/powerprofilesctl set performance";
            end = "${restorePowerProfile}";
          };
        };
      };

      # GameScope - SteamOS session compositor
      # capSysNice is omitted because the setuid wrapper it creates
      # cannot inherit capabilities inside Steam's FHS sandbox.
      # GameMode (enableRenice) handles process priority instead.
      programs.gamescope.enable = true;

      # Packages
      environment.systemPackages = with pkgs; [
        # Desktop entry for Steam with gamemode
        steam-gamemode-desktop

        discord-ptb
      ];

      # Ensure 32-bit support for games
      hardware.graphics.enable32Bit = true;
    };
}
