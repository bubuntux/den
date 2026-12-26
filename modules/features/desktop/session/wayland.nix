{ self, ... }:
{
  # What a bare Wayland compositor does not ship: notifications, launcher,
  # locker, idle handling, output management, colour temperature, keyring, file
  # manager, tray applets. One feature, not nine -- see AGENTS.md, "Session
  # Layout".
  flake.modules = {
    homeManager.session-wayland =
      {
        pkgs,
        lib,
        config,
        ...
      }:
      let
        inherit (config.den.session) wallpaper;
        anchors = lib.attrValues config.den.session.anchors;
        swaylock = "${pkgs.swaylock}/bin/swaylock";

        # One name for the companions to bind to, since `anchors` is a list and
        # wayland.systemd.target is a single unit.
        sessionTarget = "den-session.target";

        # For the modules that hardcode graphical-session.target and offer no
        # option to redirect. Requires= is left alone: nm-applet requires
        # tray.target, which stays correct.
        rebind = {
          Unit.PartOf = lib.mkForce [ sessionTarget ];
          Install.WantedBy = lib.mkForce [ sessionTarget ];
        };
      in
      {
        key = "den:homeManager.session-wayland";
        imports = with self.modules.homeManager; [
          session-options
          kanshi
          thunar
        ];

        # Rebinds kanshi, swayidle, clipman, dunst and ~30 other Wayland
        # services in one go; they all default their binding to this.
        wayland.systemd.target = sessionTarget;

        systemd.user.targets.den-session = {
          Unit = {
            Description = "Companion services for a bare Wayland session";
            # PartOf, not BindsTo, and nothing Requires an anchor -- so starting
            # this target can never start a compositor.
            PartOf = anchors;
            After = anchors;
          };
          Install.WantedBy = anchors;
        };

        # Every swaylock invocation reads this, so none of them pass an image.
        programs.swaylock = {
          enable = true;
          settings = {
            image = wallpaper;
            scaling = "fill";
          };
        };

        # No timeouts: this answers logind and nothing else, so nothing locks,
        # blanks or suspends on a timer, while `loginctl lock-session` and a
        # resume from suspend still land on a locked screen.
        services.swayidle = {
          enable = true;
          events = {
            before-sleep = "${swaylock} -f";
            lock = "${swaylock} -f";
          };
        };

        services.mako = {
          enable = true;
          settings.default-timeout = 5000;
        };

        programs.fuzzel = {
          enable = true;
          settings = {
            main = {
              font = "JetBrainsMono Nerd Font:size=12";
              terminal = "${pkgs.xdg-terminal-exec}/bin/xdg-terminal-exec";
              width = 80;
              lines = 15;
            };
            colors = {
              background = "1e1e2eee";
              text = "cdd6f4ff";
              prompt = "bac2deff";
              placeholder = "7f849cff";
              input = "cdd6f4ff";
              match = "89b4faff";
              selection = "313244ff";
              selection-text = "cdd6f4ff";
              selection-match = "89b4faff";
              counter = "7f849cff";
              border = "89b4faff";
            };
            border = {
              width = 2;
              radius = 8;
            };
          };
        };

        services.cliphist = {
          enable = true;
          allowImages = true;
          systemdTargets = [ sessionTarget ];
        };

        # Night value shared with GNOME's Night Light (night-light.nix) so a
        # machine running both looks the same after dark.
        services.gammastep = {
          enable = true;
          provider = "geoclue2";
          temperature = {
            day = 6500;
            night = self.lib.nightLightKelvin;
          };
        };
        systemd.user.services.gammastep = rebind;

        # geoclue serves no client until an agent is registered for the user;
        # GNOME uses gnome-shell, a bare session brings its own. locale.nix
        # keeps its desktop id whitelisted.
        systemd.user.services.geoclue-agent = {
          Unit = {
            Description = "Geoclue agent for the Wayland session";
            PartOf = [ sessionTarget ];
          };
          Service = {
            Type = "exec";
            ExecStart = "${pkgs.geoclue2-with-demo-agent}/libexec/geoclue-2.0/demos/agent";
            Restart = "on-failure";
          };
          Install.WantedBy = [ sessionTarget ];
        };

        services.network-manager-applet.enable = true;
        systemd.user.services.network-manager-applet = rebind;

        xdg.portal = {
          enable = true;
          xdgOpenUsePortal = false;
          # A session adds its own config.<session> block and backends on top.
          config.common.default = "gtk";
          extraPortals = [ pkgs.xdg-desktop-portal-gtk ];
        };

        xdg.terminal-exec = {
          enable = true;
          settings = lib.mapAttrs (_: _: [ config.den.session.terminalDesktop ]) config.den.session.anchors;
        };

        # Overrides the system entry, which is NotShowIn=GNOME;KDE and so would
        # autostart here. See AGENTS.md, "XDG autostart".
        xdg.configFile."autostart/ibus-daemon.desktop".text = ''
          [Desktop Entry]
          Type=Application
          Name=IBus
          Hidden=true
        '';

        # Default keyring, so PAM-unlocked secrets need no prompt.
        xdg.dataFile."keyrings/default" = {
          text = "login";
          force = true;
        };

        # Claims org.freedesktop.secrets from inside the session by adopting the
        # daemon PAM already unlocked. See AGENTS.md, "Keyring".
        services.gnome-keyring = {
          enable = true;
          components = [
            "pkcs11"
            "secrets"
            "ssh"
          ];
        };

        # Deliberately no xdg.userDirs.desktop override: it is home-wide, and
        # dropping ~/Desktop for Sway would drop it for GNOME in the same home.
        home.packages = with pkgs; [
          mako
          slurp
          warpd
          swayidle
          wl-clipboard
          wdisplays
          playerctl
          brightnessctl
          lxqt.lxqt-policykit
          xarchiver # GUI archive manager
        ];
      };

    # System half. Gated on sessionAnchors rather than on any one compositor,
    # because `imports` escapes a session's mkIf -- see AGENTS.md.
    nixos.session-wayland =
      { config, lib, ... }:
      {
        key = "den:nixos.session-wayland";
        imports = with self.modules.nixos; [
          desktop-options
          thunar
        ];

        config = lib.mkIf (config.den.desktop.sessionAnchors != { }) {
          # The enum values are the renderer and terminal module names, so the
          # host's choice is the lookup. Pushed from here rather than imported
          # by the Home Manager half, because that half cannot read NixOS config
          # -- which is also why activeBar is restated for the user.
          home-manager.sharedModules =
            map (bar: self.modules.homeManager.${bar}) config.den.desktop.barsInstalled
            ++ [
              self.modules.homeManager.${config.den.desktop.terminal}
              {
                key = "den:homeManager.active-bar";
                den.session.activeBar = config.den.desktop.bar;
              }
            ];

          # Same answer for every bare compositor, so it lives here; a session
          # only registers its own entry.
          programs.uwsm.enable = true;

          security.pam.services.swaylock = { };

          # Real-time priority for users
          security.pam.loginLimits = [
            {
              domain = "@users";
              item = "rtprio";
              type = "-";
              value = 1;
            }
          ];

          security.polkit.enable = true;

          # GDM derives its PAM config from the login service, so this covers
          # both greeters.
          services.gnome.gnome-keyring.enable = true;
          security.pam.services.login.enableGnomeKeyring = true;

          # Nothing here for blueman-applet or other tray applets: uwsm's XDG
          # autostart target starts them. See AGENTS.md, "XDG autostart".
        };
      };
  };
}
