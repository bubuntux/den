{ self, ... }:
{
  # The other renderer behind den.desktop.bar. Unlike waybar this is *one* bar
  # for every session the host installs: ironbar picks its compositor backend
  # at startup from SWAYSOCK / HYPRLAND_INSTANCE_SIGNATURE, so
  # `workspaces` needs no per-session variant. What that costs, and why the
  # readings still come from the shared scripts, is in AGENTS.md,
  # "Choosing a bar".
  flake.modules.homeManager.ironbar =
    {
      pkgs,
      lib,
      config,
      ...
    }:
    let
      c = config.lib.stylix.colors;
      h = c.withHashtag;
      # Strip " Mono" so Nerd Font icons render at full size instead of single-cell width.
      barFont = lib.removeSuffix " Mono" config.stylix.fonts.monospace.name;

      inherit (self.lib.barScripts pkgs h)
        backlightDown
        gpu
        temp
        weather
        ;

      jsonFormat = pkgs.formats.json { };
      ironbar = lib.getExe pkgs.ironbar;

      # The unit every Wayland companion follows, which is what a bar serving
      # all of them wants. session/wayland.nix points this at den-session.target.
      sessionTarget = config.wayland.systemd.target;

      installedSessions = lib.attrNames config.den.session.anchors;

      # Installed either way; only the bar the session starts is wanted by the
      # target, so the other can be reached with `systemctl --user start`.
      active = config.den.session.activeBar == "ironbar";

      scripts = import ./_scripts.nix {
        inherit
          pkgs
          lib
          ironbar
          barFont
          installedSessions
          weather
          ;
      };

      settings = import ./_settings.nix {
        inherit
          pkgs
          lib
          installedSessions
          backlightDown
          scripts
          ;
      };

      vars = import ./_vars.nix {
        inherit
          pkgs
          lib
          h
          ironbar
          installedSessions
          gpu
          temp
          scripts
          ;
      };

      # Everything polled once and pushed to every bar as an ironvar (plus
      # dynamic warning/critical classes via `ironbar style`). One process for N
      # monitors, where a script module is N processes.
      #
      # A producer hangs off the bar rather than the session, so the session
      # wants one unit and `systemctl --user start ironbar` brings the lot.
      varsService =
        {
          name,
          interval,
          batteryInterval ? interval,
          packages ? [ ],
          init ? "",
          body,
        }:
        let
          sleepCmd =
            if batteryInterval == interval then
              "sleep ${toString interval}"
            else
              ''
                poll_sleep=${toString interval}
                for ps in /sys/class/power_supply/BAT*; do
                  [ -d "$ps" ] || continue
                  if [ "$(cat "$ps/status" 2>/dev/null || true)" = "Discharging" ]; then
                    poll_sleep=${toString batteryInterval}
                    break
                  fi
                done
                sleep "$poll_sleep"
              '';
        in
        {
          Unit = {
            Description = "Ironbar values for ${name}";
            PartOf = [ "ironbar.service" ];
            After = [ "ironbar.service" ];
          };
          Service = {
            ExecStart = lib.getExe (
              pkgs.writeShellApplication {
                name = "ironbar-${name}";
                runtimeInputs = [
                  pkgs.coreutils
                  pkgs.jq
                ]
                ++ packages;
                text = ''
                  # Wait until ironbar's IPC socket is accepting requests so
                  # long-interval producers (like weather) do not lose tick 1
                  # and then sleep for 15 minutes.
                  until ${ironbar} ping >/dev/null 2>&1; do
                    sleep 0.2
                  done

                  declare -A _prev_var=()
                  set_var() {
                    if [ "''${_prev_var[$1]+set}" = "set" ] && [ "''${_prev_var[$1]}" = "$2" ]; then
                      return 0
                    fi
                    _prev_var[$1]="$2"
                    ${ironbar} var set "$1" "$2" >/dev/null 2>&1 || true
                  }
                  ${init}
                  while :; do
                    ${body}
                    ${sleepCmd}
                  done
                '';
              }
            );
            Restart = "on-failure";
          };
          Install.WantedBy = [ "ironbar.service" ];
        };

      configFile = jsonFormat.generate "ironbar-config.json" settings;

      styleFile = pkgs.writeText "ironbar-style.css" ''
        @define-color base ${h.base00};
        @define-color mantle ${h.base01};
        @define-color surface0 ${h.base02};
        @define-color text ${h.base05};
        @define-color subtext0 ${h.base04};
        @define-color blue ${h.base0D};
        @define-color lavender ${h.base07};
        @define-color green ${h.base0B};
        @define-color yellow ${h.base0A};
        @define-color red ${h.base08};
        @define-color peach ${h.base09};
        @define-color mauve ${h.base0E};
        @define-color teal ${h.base0C};
        @define-color sky ${h.base0C};
        @define-color pink ${h.base0F};

        * {
          font-family: "${barFont}", "Symbols Nerd Font", monospace;
          font-size: 13px;
        }

        #bar {
          background-color: rgba(${c.base00-rgb-r}, ${c.base00-rgb-g}, ${c.base00-rgb-b}, 0.85);
        }

        ${builtins.readFile ./_style.css}
      '';
    in
    {
      key = "den:homeManager.ironbar";
      imports = [ self.modules.homeManager.session-options ];

      home.packages = [ pkgs.ironbar ];

      # For running the bar by hand; the unit names the store paths.
      xdg.configFile = {
        "ironbar/config.json".source = configFile;
        "ironbar/style.css".source = styleFile;
      };

      systemd.user.services = {
        ironbar = {
          Unit = {
            Description = "Ironbar";
            Documentation = "https://github.com/JakeStanger/ironbar/wiki";
            PartOf = [ sessionTarget ];
            After = [ sessionTarget ];
            ConditionEnvironment = "WAYLAND_DISPLAY";
            X-Reload-Triggers = [
              "${configFile}"
              "${styleFile}"
            ];
          };
          Service = {
            ExecStart = "${ironbar} -c ${configFile} -t ${styleFile}";
            Restart = "on-failure";
          };
          Install.WantedBy = lib.optional active sessionTarget;
        };

        ironbar-vars = varsService {
          name = "vars";
          interval = 5;
          batteryInterval = 15;
          inherit (vars) packages init body;
        };

        # Its own unit rather than a slow branch of the one above: the fetch
        # has a 10s curl timeout, and the GPU reading must not wait on it.
        ironbar-weather = varsService {
          name = "weather";
          interval = 900;
          body = ''
            ${lib.getExe scripts.weatherPush}
          '';
        };
      };
    };
}
