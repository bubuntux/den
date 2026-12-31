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

      # Ironbar's own support matrix, from its docs. A module goes in only when
      # every session on this host can back it: one config serves them all, and
      # a module whose compositor is missing is dropped with an error in the
      # journal rather than a message on screen.
      supportedBy = {
        workspaces = [
          "sway"
          "hyprland"
        ];
        bindmode = [
          "sway"
          "hyprland"
        ];
      };
      whereSupported =
        module:
        lib.optional (lib.all (id: lib.elem id supportedBy.${module.type}) installedSessions) module;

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

                  set_var() { ${ironbar} var set "$1" "$2" >/dev/null 2>&1 || true; }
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

      weatherPopupKeys = [
        "hero"
        "meta"
        "metrics"
        "h0"
        "h1"
        "h2"
        "h3"
        "h4"
        "h5"
        "daily"
      ];

      weatherPush = pkgs.writeShellApplication {
        name = "ironbar-weather-push";
        runtimeInputs = [ pkgs.jq ];
        text = ''
          w_out=$(${lib.getExe weather} both)
          for u in c f; do
            ${ironbar} var set "weather_$u" "$(jq -r ".$u.text // \"\"" <<<"$w_out")" >/dev/null 2>&1 || true
            ${ironbar} var set "weather_tooltip_$u" "$(jq -r ".$u.tooltip // \"\"" <<<"$w_out")" >/dev/null 2>&1 || true
            for k in ${lib.concatStringsSep " " weatherPopupKeys}; do
              ${ironbar} var set "weather_''${u}_''${k}" "$(jq -r ".$u.popup.$k // \"\"" <<<"$w_out")" >/dev/null 2>&1 || true
            done
          done
        '';
      };

      weatherRefresh = pkgs.writeShellApplication {
        name = "ironbar-weather-refresh";
        text = ''
          rm -f /tmp/bar-weather-cache.json
          exec ${lib.getExe weatherPush}
        '';
      };

      mkWeatherModule = unit: {
        type = "custom";
        name = "weather-${unit}";
        class = "weather";
        show_if = "#weather_${unit}";
        tooltip = "#weather_tooltip_${unit}";
        on_click_right = lib.getExe weatherRefresh;
        bar = [
          {
            type = "button";
            name = "weather-${unit}-btn";
            class = "weather-btn";
            label = "#weather_${unit}";
            on_click = "popup:toggle";
          }
        ];
        popup = [
          {
            type = "box";
            orientation = "vertical";
            class = "weather-popup";
            widgets = [
              {
                type = "box";
                orientation = "horizontal";
                class = "weather-header";
                widgets = [
                  {
                    type = "label";
                    class = "weather-hero";
                    label = "#weather_${unit}_hero";
                  }
                  {
                    type = "label";
                    class = "weather-meta";
                    label = "#weather_${unit}_meta";
                  }
                  {
                    type = "button";
                    class = "weather-refresh";
                    label = "󰑓";
                    on_click = "!${lib.getExe weatherRefresh}";
                  }
                ];
              }
              {
                type = "label";
                class = "weather-metrics";
                label = "#weather_${unit}_metrics";
              }
              {
                type = "box";
                orientation = "horizontal";
                class = "weather-hourly";
                widgets = map (i: {
                  type = "label";
                  class = "weather-hour";
                  justify = "center";
                  label = "#weather_${unit}_h${toString i}";
                }) (lib.range 0 5);
              }
              {
                type = "label";
                class = "weather-daily";
                label = "#weather_${unit}_daily";
              }
            ];
          }
        ];
      };

      scratchpadSlots = lib.range 0 7;
      alertSlots = lib.range 0 5;

      powerProfileSet = pkgs.writeShellApplication {
        name = "ironbar-power-profile-set";
        runtimeInputs = [ pkgs.power-profiles-daemon ];
        text = ''
          target="''${1:-}"
          [ -n "$target" ] || exit 0
          powerprofilesctl set "$target" 2>/dev/null || exit 0
        '';
      };

      powerProfileCycle = pkgs.writeShellApplication {
        name = "ironbar-power-profile-cycle";
        runtimeInputs = with pkgs; [
          gnugrep
          power-profiles-daemon
        ];
        text = ''
          current=$(powerprofilesctl get 2>/dev/null || true)
          [ -n "$current" ] || exit 0
          has_perf=false
          if powerprofilesctl list 2>/dev/null | grep -q 'performance:'; then
            has_perf=true
          fi
          case "$current" in
            power-saver) next="balanced" ;;
            balanced)
              if [ "$has_perf" = true ]; then next="performance"; else next="power-saver"; fi
              ;;
            *) next="power-saver" ;;
          esac
          powerprofilesctl set "$next" 2>/dev/null || exit 0
        '';
      };

      scratchpadFocus = pkgs.writeShellApplication {
        name = "ironbar-scratchpad-focus";
        runtimeInputs = [
          pkgs.coreutils
          pkgs.gnused
        ]
        ++ lib.optional (lib.elem "sway" installedSessions) pkgs.sway;
        text = ''
          idx="''${1:-}"
          file="''${XDG_RUNTIME_DIR:-/tmp}/ironbar-scratchpad-ids"
          [[ "$idx" =~ ^[0-9]+$ ]] && [ -r "$file" ] || exit 0
          id=$(sed -n "$((idx + 1))p" "$file" 2>/dev/null || true)
          [ -n "$id" ] || exit 0
          swaymsg "[con_id=$id] scratchpad show" >/dev/null 2>&1 || true
        '';
      };

      alertAction = pkgs.writeShellApplication {
        name = "ironbar-alert-action";
        runtimeInputs = with pkgs; [
          coreutils
          gnused
          systemd
          xdg-terminal-exec
        ];
        text = ''
          action="''${1:-}"
          idx="''${2:-}"
          file="''${XDG_RUNTIME_DIR:-/tmp}/ironbar-alerts"
          [[ "$idx" =~ ^[0-9]+$ ]] && [ -r "$file" ] || exit 0
          entry=$(sed -n "$((idx + 1))p" "$file" 2>/dev/null || true)
          [ -n "$entry" ] || exit 0
          scope="''${entry%%	*}"
          unit="''${entry#*	}"
          [ -n "$unit" ] || exit 0

          case "$action" in
            logs)
              if [ "$scope" = "user" ]; then
                # shellcheck disable=SC2016
                xdg-terminal-exec sh -c 'journalctl --user -u "$1" -n 100 --no-pager; printf "\nPress Enter to close..."; read -r _' _ "$unit" &
              else
                # shellcheck disable=SC2016
                xdg-terminal-exec sh -c 'journalctl -u "$1" -n 100 --no-pager; printf "\nPress Enter to close..."; read -r _' _ "$unit" &
              fi
              ;;
            restart)
              if [ "$scope" = "user" ]; then
                systemctl --user restart "$unit" >/dev/null 2>&1 || true
              else
                # shellcheck disable=SC2016
                xdg-terminal-exec sh -c 'sudo systemctl restart "$1"; systemctl status "$1" --no-pager; printf "\nPress Enter to close..."; read -r _' _ "$unit" &
              fi
              ;;
          esac
        '';
      };

      worldClock = pkgs.writeShellApplication {
        name = "ironbar-world-clock";
        runtimeInputs = with pkgs; [
          fuzzel
          python3
          wl-clipboard
        ];
        text = ''
          selection=$(
            TZDIR="${pkgs.tzdata}/share/zoneinfo" python3 - <<'PY' | fuzzel --dmenu --prompt "󰥔 " --font "${barFont}:size=14" --width 68 --lines 15 || true
          from datetime import datetime, timezone
          from zoneinfo import ZoneInfo

          now = datetime.now(timezone.utc)
          zones = {"UTC"}
          with open("${pkgs.tzdata}/share/zoneinfo/zone1970.tab", encoding="utf-8") as f:
              for line in f:
                  if not line.startswith("#") and line.strip():
                      zones.add(line.split("\t")[2].strip())

          rows = []
          for name in zones:
              try:
                  dt = now.astimezone(ZoneInfo(name))
              except Exception:
                  continue
              offset = dt.utcoffset()
              secs = int(offset.total_seconds()) if offset is not None else 0
              sign = "+" if secs >= 0 else "-"
              h, m = divmod(abs(secs) // 60, 60)
              abbr = dt.tzname() or ""
              rows.append((
                  secs,
                  name,
                  f"{dt.strftime('%I:%M %p  %a')}  UTC{sign}{h:02d}:{m:02d}  {name} ({abbr})",
              ))

          for _, _, line in sorted(rows):
              print(line)
          PY
          )
          if [ -n "$selection" ]; then
            printf '%s\n' "$selection" | wl-copy
          fi
        '';
      };

      settings = {
        position = "top";
        height = 30;
        popup_autohide = true;

        ironvar_defaults = {
          scratchpad = "";
          scratchpad_tooltip = "";
          sp_more = "";
          weather_c = "";
          weather_tooltip_c = "";
          weather_f = "";
          weather_tooltip_f = "";
          clock_tooltip = "";
          alerts = "";
          alerts_tooltip = "";
          alert_more = "";
          privacy = "";
          privacy_tooltip = "";
          mic_active = "";
          gamemode = "";
          gamemode_tooltip = "";
          cpu = "";
          cpu_tooltip = "";
          memory = "";
          memory_tooltip = "";
          temp = "";
          temp_tooltip = "";
          gpu = "";
          gpu_tooltip = "";
          on_battery = "";
          show_battery = "";
          battery_tooltip = "";
          power_profile = "";
          power_profile_tooltip = "";
          pp_has_perf = "";
          pp_label_performance = "󰓅  Performance";
          pp_label_balanced = "󰾅  Balanced";
          pp_label_power_saver = "󰾆  Power Saver";
        }
        // builtins.listToAttrs (
          lib.concatMap (u: map (k: lib.nameValuePair "weather_${u}_${k}" "") weatherPopupKeys) [
            "c"
            "f"
          ]
          ++ map (i: lib.nameValuePair "sp_${toString i}" "") scratchpadSlots
          ++ map (i: lib.nameValuePair "alert_${toString i}" "") alertSlots
        );

        start =
          whereSupported { type = "workspaces"; }
          ++ whereSupported { type = "bindmode"; }
          ++ [
            {
              type = "custom";
              name = "scratchpad";
              show_if = "#scratchpad";
              tooltip = "#scratchpad_tooltip";
              bar = [
                {
                  type = "button";
                  class = "scratchpad-btn";
                  label = "#scratchpad";
                  on_click = "popup:toggle";
                }
              ];
              popup = [
                {
                  type = "box";
                  orientation = "vertical";
                  class = "menu-popup";
                  widgets = [
                    {
                      type = "label";
                      class = "menu-title";
                      label = "Scratchpad";
                    }
                  ]
                  ++ map (i: {
                    type = "button";
                    class = "menu-item";
                    show_if = "#sp_${toString i}";
                    label = "#sp_${toString i}";
                    on_click = "!${lib.getExe scratchpadFocus} ${toString i}";
                  }) scratchpadSlots
                  ++ [
                    {
                      type = "label";
                      class = "menu-more";
                      show_if = "#sp_more";
                      label = "#sp_more";
                    }
                  ];
                }
              ];
            }
            {
              type = "music";
              format = "{title} - {artist}";
              show_status_icon = true;
              icons = {
                play = "󰐊";
                pause = "󰏤";
              };
              truncate = {
                mode = "end";
                max_length = 45;
              };
              on_click_middle = "${pkgs.playerctl}/bin/playerctl previous";
              on_click_right = "${pkgs.playerctl}/bin/playerctl next";
              on_scroll_up = "${pkgs.playerctl}/bin/playerctl volume 0.05+";
              on_scroll_down = "${pkgs.playerctl}/bin/playerctl volume 0.05-";
            }
            {
              type = "focused";
              show_icon = false;
              show_title = true;
              truncate = {
                mode = "end";
                max_length = 45;
              };
            }
          ];

        center = [
          (mkWeatherModule "c")
          {
            type = "custom";
            name = "alerts";
            show_if = "#alerts";
            tooltip = "#alerts_tooltip";
            bar = [
              {
                type = "button";
                class = "alerts-btn";
                label = "#alerts";
                on_click = "popup:toggle";
              }
            ];
            popup = [
              {
                type = "box";
                orientation = "vertical";
                class = "menu-popup";
                widgets = [
                  {
                    type = "label";
                    class = "menu-title";
                    label = "Failed Units";
                  }
                ]
                ++ map (i: {
                  type = "box";
                  orientation = "horizontal";
                  class = "alert-row";
                  show_if = "#alert_${toString i}";
                  widgets = [
                    {
                      type = "label";
                      class = "alert-unit";
                      label = "#alert_${toString i}";
                    }
                    {
                      type = "button";
                      class = "alert-action";
                      label = "󰌱 Logs";
                      on_click = "!${lib.getExe alertAction} logs ${toString i}";
                    }
                    {
                      type = "button";
                      class = "alert-action";
                      label = "󰑓";
                      on_click = "!${lib.getExe alertAction} restart ${toString i}";
                    }
                  ];
                }) alertSlots
                ++ [
                  {
                    type = "label";
                    class = "menu-more";
                    show_if = "#alert_more";
                    label = "#alert_more";
                  }
                ];
              }
            ];
          }
          {
            type = "label";
            name = "privacy";
            label = "#privacy";
            tooltip = "#privacy_tooltip";
            show_if = "#privacy";
          }
          {
            type = "label";
            name = "gamemode";
            label = "#gamemode";
            tooltip = "#gamemode_tooltip";
            show_if = "#gamemode";
          }
          {
            type = "clock";
            format = "󰥔 %I:%M %p";
            format_popup = "%A, %B %d, %Y (%r)";
            tooltip = "#clock_tooltip";
            show_week_numbers = true;
            on_click_right = lib.getExe worldClock;
          }
          (mkWeatherModule "f")
        ];

        end = [
          {
            type = "label";
            name = "cpu";
            label = "#cpu";
            tooltip = "#cpu_tooltip";
            show_if = "#cpu";
          }
          {
            type = "label";
            name = "memory";
            label = "#memory";
            tooltip = "#memory_tooltip";
            show_if = "#memory";
          }
          {
            type = "label";
            name = "temp";
            label = "#temp";
            tooltip = "#temp_tooltip";
            show_if = "#temp";
          }
          {
            type = "label";
            name = "gpu";
            label = "#gpu";
            tooltip = "#gpu_tooltip";
            show_if = "#gpu";
          }
          {
            type = "volume";
            show_sinks = true;
            show_sources = false;
            format = "{percentage}% {icon}";
            mute_format = "{icon}";
            max_volume = 125;
            icons = {
              volume = "󰕾";
              muted = "󰝟";
            };
            profiles = {
              medium = {
                when = 66.66;
                icons.volume = "󰖀";
              };
              low = {
                when = 33.33;
                icons.volume = "󰕿";
              };
            };
            on_click_right = "${pkgs.wireplumber}/bin/wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle";
            on_scroll_up = "${pkgs.wireplumber}/bin/wpctl set-volume -l 1.25 @DEFAULT_AUDIO_SINK@ 5%+";
            on_scroll_down = "${pkgs.wireplumber}/bin/wpctl set-volume @DEFAULT_AUDIO_SINK@ 5%-";
          }
          {
            type = "volume";
            show_sinks = false;
            show_sources = true;
            show_if = "#mic_active";
            format = "{percentage}% {icon}";
            mute_format = "{icon}";
            on_click_right = "${pkgs.wireplumber}/bin/wpctl set-mute @DEFAULT_AUDIO_SOURCE@ toggle";
            on_scroll_up = "${pkgs.wireplumber}/bin/wpctl set-volume -l 1.0 @DEFAULT_AUDIO_SOURCE@ 5%+";
            on_scroll_down = "${pkgs.wireplumber}/bin/wpctl set-volume @DEFAULT_AUDIO_SOURCE@ 5%-";
          }
          {
            type = "battery";
            show_icon = false;
            show_label = true;
            show_if = "#show_battery";
            disable_popup = true;
            tooltip = "#battery_tooltip";
            format = "󰁹 {percentage}%";
            use_default_profiles = false;
            profiles = {
              charging = {
                when = {
                  percent = 100;
                  charging = true;
                };
                format = "󰂄 {percentage}%";
              };
              high = {
                when = {
                  percent = 90;
                  charging = false;
                };
                format = "󰂁 {percentage}%";
              };
              medium = {
                when = {
                  percent = 60;
                  charging = false;
                };
                format = "󰁾 {percentage}%";
              };
              warning = {
                when = {
                  percent = 30;
                  charging = false;
                };
                format = "󰁼 {percentage}%";
              };
              critical = {
                when = {
                  percent = 15;
                  charging = false;
                };
                format = "󰁺 {percentage}%";
              };
            };
          }
          {
            type = "brightness";
            show_if = "#on_battery";
            format = "󰃠 {percentage}%";
            use_default_profiles = false;
            profiles = {
              medium = {
                when = 66;
                format = "󰃟 {percentage}%";
              };
              low = {
                when = 33;
                format = "󰃞 {percentage}%";
              };
            };
            on_click_left = "${pkgs.brightnessctl}/bin/brightnessctl set 10%";
            on_click_middle = "${pkgs.brightnessctl}/bin/brightnessctl set 50%";
            on_click_right = "${pkgs.brightnessctl}/bin/brightnessctl set 100%";
            on_scroll_up = "${pkgs.brightnessctl}/bin/brightnessctl set 5%+";
            on_scroll_down = lib.getExe backlightDown;
          }
          {
            type = "custom";
            name = "power-profile";
            show_if = "#power_profile";
            tooltip = "#power_profile_tooltip";
            on_click_right = lib.getExe powerProfileCycle;
            bar = [
              {
                type = "button";
                class = "power-profile-btn";
                label = "#power_profile";
                on_click = "popup:toggle";
              }
            ];
            popup = [
              {
                type = "box";
                orientation = "vertical";
                class = "menu-popup";
                widgets = [
                  {
                    type = "label";
                    class = "menu-title";
                    label = "Power Profile";
                  }
                  {
                    type = "button";
                    name = "pp-power-saver";
                    class = "pp-item";
                    justify = "left";
                    label = "#pp_label_power_saver";
                    on_click = "!${lib.getExe powerProfileSet} power-saver";
                  }
                  {
                    type = "button";
                    name = "pp-balanced";
                    class = "pp-item";
                    justify = "left";
                    label = "#pp_label_balanced";
                    on_click = "!${lib.getExe powerProfileSet} balanced";
                  }
                  {
                    type = "button";
                    name = "pp-performance";
                    class = "pp-item";
                    justify = "left";
                    show_if = "#pp_has_perf";
                    label = "#pp_label_performance";
                    on_click = "!${lib.getExe powerProfileSet} performance";
                  }
                ];
              }
            ];
          }
          {
            type = "tray";
            icon_size = 16;
          }
        ];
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

        ${builtins.readFile ./_ironbar-style.css}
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
          packages =
            with pkgs;
            [
              coreutils
              dbus
              gawk
              gnugrep
              pipewire
              power-profiles-daemon
              systemd
            ]
            ++ lib.optional (lib.elem "sway" installedSessions) pkgs.sway;
          init = ''
            trap 'kill 0' EXIT
            prev_cpu_total=0
            prev_cpu_idle=0

            strip_markup() {
              jq -r '.tooltip
                | gsub("<[^>]+>"; "")
                | gsub("&amp;"; "&")
                | gsub("&lt;"; "<")
                | gsub("&gt;"; ">")
                | gsub("&quot;"; "\"")
                | gsub("&apos;"; "\u0027")' <<<"$1"
            }

            set_class() {
              local module="$1" cls="$2"
              if [ "$cls" = "warning" ]; then
                ${ironbar} style add-class "$module" warning >/dev/null 2>&1 || true
                ${ironbar} style remove-class "$module" critical >/dev/null 2>&1 || true
              elif [ "$cls" = "critical" ]; then
                ${ironbar} style add-class "$module" critical >/dev/null 2>&1 || true
                ${ironbar} style remove-class "$module" warning >/dev/null 2>&1 || true
              else
                ${ironbar} style remove-class "$module" warning >/dev/null 2>&1 || true
                ${ironbar} style remove-class "$module" critical >/dev/null 2>&1 || true
              fi
            }

            update_battery_tooltip() {
              local ps status now full rate secs mins hrs rem_m tip=""
              for ps in /sys/class/power_supply/BAT*; do
                [ -d "$ps" ] || continue
                status=$(cat "$ps/status" 2>/dev/null || true)
                if [ -r "$ps/energy_now" ] && [ -r "$ps/energy_full" ] && [ -r "$ps/power_now" ]; then
                  now=$(cat "$ps/energy_now" 2>/dev/null || echo 0)
                  full=$(cat "$ps/energy_full" 2>/dev/null || echo 0)
                  rate=$(cat "$ps/power_now" 2>/dev/null || echo 0)
                elif [ -r "$ps/charge_now" ] && [ -r "$ps/charge_full" ] && [ -r "$ps/current_now" ]; then
                  now=$(cat "$ps/charge_now" 2>/dev/null || echo 0)
                  full=$(cat "$ps/charge_full" 2>/dev/null || echo 0)
                  rate=$(cat "$ps/current_now" 2>/dev/null || echo 0)
                else
                  rate=0
                fi
                if [ "$rate" -gt 0 ]; then
                  if [ "$status" = "Discharging" ]; then
                    secs=$((now * 3600 / rate))
                    mins=$((secs / 60))
                    hrs=$((mins / 60))
                    rem_m=$((mins % 60))
                    tip="''${hrs}h ''${rem_m}m remaining"
                  elif [ "$status" = "Charging" ] && [ "$full" -gt "$now" ]; then
                    secs=$(((full - now) * 3600 / rate))
                    mins=$((secs / 60))
                    hrs=$((mins / 60))
                    rem_m=$((mins % 60))
                    tip="''${hrs}h ''${rem_m}m until full"
                  else
                    tip="$status"
                  fi
                else
                  tip="$status"
                fi
                break
              done
              set_var battery_tooltip "$tip"
            }

            update_power_state() {
              local on_bat="" show_bat="" ps status
              for ps in /sys/class/power_supply/BAT*; do
                [ -d "$ps" ] || continue
                status=$(cat "$ps/status" 2>/dev/null || true)
                if [ "$status" = "Discharging" ]; then
                  on_bat="1"
                  show_bat="1"
                  break
                elif [ "$status" = "Charging" ]; then
                  show_bat="1"
                fi
              done
              set_var on_battery "$on_bat"
              set_var show_battery "$show_bat"
              update_battery_tooltip
            }

            update_scratchpad() {
              local sp_out i lbl
              sp_out=$(swaymsg -t get_tree 2>/dev/null | jq -c '
                def trunc($n): if length > $n then .[0:($n - 1)] + "…" else . end;
                [ .. | select(.name? == "__i3_scratch")
                  | ((.floating_nodes // []) + (.nodes // []))[] ] as $nodes
                | ($nodes | length) as $n
                | if $n == 0 then { text: "", tooltip: "", ids: [], labels: [], more: "" }
                  else {
                    text: ((if $n == 1 then "󰖲" else "󰖯" end) + " \($n)"),
                    tooltip: ($nodes | map("\(.app_id // .window_properties.class // "window"): \(.name // "")") | join("\n")),
                    ids: ($nodes[0:8] | map(.id)),
                    labels: ($nodes[0:8] | map("\(.app_id // .window_properties.class // "window"): \(.name // "")" | trunc(42))),
                    more: (if $n > 8 then "+\($n - 8) more" else "" end)
                  } end
              ' 2>/dev/null || echo '{"text":"","tooltip":"","ids":[],"labels":[],"more":""}')
              set_var scratchpad "$(jq -r .text <<<"$sp_out")"
              set_var scratchpad_tooltip "$(jq -r .tooltip <<<"$sp_out")"
              set_var sp_more "$(jq -r .more <<<"$sp_out")"
              jq -r '.ids[]' <<<"$sp_out" > "''${XDG_RUNTIME_DIR:-/tmp}/ironbar-scratchpad-ids" 2>/dev/null || true
              for i in ${lib.concatMapStringsSep " " toString scratchpadSlots}; do
                lbl=$(jq -r --argjson i "$i" '.labels[$i] // ""' <<<"$sp_out")
                set_var "sp_$i" "$lbl"
              done
            }

            update_privacy() {
              local priv_out
              priv_out=$(pw-dump 2>/dev/null | jq -c '
                [ .[] | select(.type == "PipeWire:Interface:Node" and .info.state == "running") ] as $nodes
                | [ $nodes[] | select(.info.props."media.class" == "Stream/Input/Audio")
                    | (.info.props."application.name" // .info.props."node.name" // "Audio In") ] as $audio
                | [ $nodes[] | select(
                      .info.props."media.class" == "Stream/Input/Video"
                      and (((.info.props."node.name" // "") + " " + (.info.props."application.name" // "") + " " + (.info.props."media.name" // ""))
                           | ascii_downcase | test("xdg-desktop-portal|screencast|screen"))
                    ) | (.info.props."application.name" // .info.props."node.name" // "Screenshare") ] as $screen
                | {
                    mic_active: (if ($audio | length) > 0 then "1" else "" end),
                    text: (
                      (if ($screen | length) > 0 then ["󰍹"] else [] end)
                      + (if ($audio | length) > 0 then ["󰍬"] else [] end)
                      | join(" ")
                    ),
                    tooltip: (
                      (if ($screen | length) > 0 then ["Screenshare: " + ($screen | unique | join(", "))] else [] end)
                      + (if ($audio | length) > 0 then ["Audio In: " + ($audio | unique | join(", "))] else [] end)
                      | join("\n")
                    )
                  }
              ' 2>/dev/null || echo '{"mic_active":"","text":"","tooltip":""}')
              set_var privacy "$(jq -r .text <<<"$priv_out")"
              set_var privacy_tooltip "$(jq -r .tooltip <<<"$priv_out")"
              set_var mic_active "$(jq -r .mic_active <<<"$priv_out")"
            }

            update_gamemode() {
              local gm_count
              gm_count=$(busctl --user get-property com.feralinteractive.GameMode \
                /com/feralinteractive/GameMode com.feralinteractive.GameMode ClientCount 2>/dev/null \
                | awk '{print $2}' || echo 0)
              if [[ "$gm_count" =~ ^[0-9]+$ ]] && [ "$gm_count" -gt 0 ]; then
                if [ "$gm_count" -gt 1 ]; then
                  set_var gamemode "󰊴 $gm_count"
                else
                  set_var gamemode "󰊴"
                fi
                set_var gamemode_tooltip "GameMode active ($gm_count)"
              else
                set_var gamemode ""
                set_var gamemode_tooltip ""
              fi
            }

            update_alerts() {
              local sys_failed usr_failed alerts_out i lbl
              sys_failed=$(systemctl list-units --failed --output=json 2>/dev/null || echo '[]')
              usr_failed=$(systemctl --user list-units --failed --output=json 2>/dev/null || echo '[]')
              alerts_out=$(jq -nc --argjson s "$sys_failed" --argjson u "$usr_failed" --arg sub "${h.base04}" '
                (($s | map({ scope: "system", tag: "sys", unit: .unit }))
                 + ($u | map({ scope: "user", tag: "usr", unit: .unit }))) as $all
                | ($all | length) as $n
                | if $n == 0 then { text: "", tooltip: "", entries: [], labels: [], more: "" }
                  else {
                    text: "󰒏 \($n)",
                    tooltip: ($all | map("\(.scope): \(.unit)") | join("\n")),
                    entries: ($all[0:6] | map("\(.scope)\t\(.unit)")),
                    labels: ($all[0:6] | map("<span color=\"\($sub)\">\(.tag)</span> \(.unit | @html)")),
                    more: (if $n > 6 then "+\($n - 6) more" else "" end)
                  } end
              ')
              set_var alerts "$(jq -r .text <<<"$alerts_out")"
              set_var alerts_tooltip "$(jq -r .tooltip <<<"$alerts_out")"
              set_var alert_more "$(jq -r .more <<<"$alerts_out")"
              jq -r '.entries[]' <<<"$alerts_out" > "''${XDG_RUNTIME_DIR:-/tmp}/ironbar-alerts" 2>/dev/null || true
              for i in ${lib.concatMapStringsSep " " toString alertSlots}; do
                lbl=$(jq -r --argjson i "$i" '.labels[$i] // ""' <<<"$alerts_out")
                set_var "alert_$i" "$lbl"
              done
            }

            pp_row() {
              local key="$1" icon="$2" title="$3" sub="$4" accent="$5" active="$6"
              local pad=$((16 - ''${#title}))
              local spaces=""
              while [ "$pad" -gt 0 ]; do
                spaces="$spaces "
                pad=$((pad - 1))
              done
              if [ "$active" = "$key" ]; then
                printf '<span color="%s"><b>%s  %s%s●</b></span>\n<span size="small" color="${h.base04}">    %s</span>' \
                  "$accent" "$icon" "$title" "$spaces" "$sub"
              else
                printf '%s  %s%s \n<span size="small" color="${h.base04}">    %s</span>' \
                  "$icon" "$title" "$spaces" "$sub"
              fi
            }

            update_power_profile() {
              local profile has_perf=""
              profile=$(powerprofilesctl get 2>/dev/null || true)
              if powerprofilesctl list 2>/dev/null | grep -q 'performance:'; then
                has_perf="1"
              fi
              set_var pp_has_perf "$has_perf"
              case "$profile" in
                performance) set_var power_profile "󰓅"; set_var power_profile_tooltip "Power profile: performance" ;;
                balanced)    set_var power_profile "󰾅"; set_var power_profile_tooltip "Power profile: balanced" ;;
                power-saver) set_var power_profile "󰾆"; set_var power_profile_tooltip "Power profile: power-saver" ;;
                *)           set_var power_profile "";  set_var power_profile_tooltip "" ;;
              esac
              set_var pp_label_power_saver "$(pp_row power-saver "󰾆" "Power Saver" "Extend battery life" "${h.base0B}" "$profile")"
              set_var pp_label_balanced "$(pp_row balanced "󰾅" "Balanced" "Default speed &amp; power" "${h.base0C}" "$profile")"
              set_var pp_label_performance "$(pp_row performance "󰓅" "Performance" "Max CPU performance" "${h.base09}" "$profile")"
              for p in performance balanced power-saver; do
                if [ "$profile" = "$p" ]; then
                  ${ironbar} style add-class "pp-$p" active >/dev/null 2>&1 || true
                else
                  ${ironbar} style remove-class "pp-$p" active >/dev/null 2>&1 || true
                fi
              done
            }

            # Initial snapshot for event-driven widgets
            update_power_state
            update_privacy
            update_gamemode
            update_alerts
            update_power_profile

            # Event listener: Sway scratchpad
            if [ -n "''${SWAYSOCK:-}" ] && command -v swaymsg >/dev/null 2>&1; then
              update_scratchpad
              (
                while :; do
                  swaymsg -t subscribe -m '["window"]' 2>/dev/null \
                    | jq --unbuffered -r '.change // empty' 2>/dev/null \
                    | while IFS= read -r change; do
                      case "$change" in
                        move|close|new|title|floating) update_scratchpad ;;
                      esac
                    done
                  sleep 2
                done
              ) &
            fi

            # Event listener: PipeWire privacy & active mic
            # Match added/changed/removed headers (changed/removed omit the
            # PipeWire:Interface:Node type line) and debounce bursts.
            (
              while :; do
                pw-mon -N -o -a -p 2>/dev/null | while IFS= read -r line; do
                  case "$line" in
                    added:*|changed:*|removed:*)
                      while IFS= read -r -t 0.25 _; do :; done
                      update_privacy
                      ;;
                  esac
                done
                sleep 2
              done
            ) &

            # Event listener: GameMode
            (
              while :; do
                busctl --user monitor --json=short \
                  --match="type='signal',interface='org.freedesktop.DBus.Properties',path='/com/feralinteractive/GameMode'" \
                  2>/dev/null | while IFS= read -r _; do
                    update_gamemode
                  done
                sleep 2
              done
            ) &

            # Event listener: Power profile (dbus-monitor uses AddMatch, which works unprivileged on the system bus)
            (
              while :; do
                dbus-monitor --system --profile \
                  "type='signal',interface='org.freedesktop.DBus.Properties',path='/org/freedesktop/UPower/PowerProfiles'" \
                  2>/dev/null | while IFS= read -r line; do
                    case "$line" in
                      *PropertiesChanged*) update_power_profile ;;
                    esac
                  done
                sleep 2
              done
            ) &

            # Event listeners: systemd failed units (system + user)
            (
              while :; do
                dbus-monitor --system \
                  "type='signal',sender='org.freedesktop.systemd1',interface='org.freedesktop.DBus.Properties',path='/org/freedesktop/systemd1'" \
                  2>/dev/null | while IFS= read -r line; do
                    case "$line" in
                      *NFailedUnits*) update_alerts ;;
                    esac
                  done
                sleep 2
              done
            ) &
            (
              while :; do
                busctl --user monitor --json=short \
                  --match="type='signal',sender='org.freedesktop.systemd1',interface='org.freedesktop.DBus.Properties',path='/org/freedesktop/systemd1'" \
                  2>/dev/null | while IFS= read -r line; do
                    case "$line" in
                      *NFailedUnits*) update_alerts ;;
                    esac
                  done
                sleep 2
              done
            ) &

            # Event listener: AC power & charge-state transitions
            (
              while :; do
                udevadm monitor --udev --subsystem-match=power_supply \
                  2>/dev/null | while IFS= read -r line; do
                    case "$line" in
                      UDEV*)
                        while IFS= read -r -t 0.2 _; do :; done
                        update_power_state
                        ;;
                    esac
                  done
                sleep 2
              done
            ) &
          '';
          body = ''
            # CPU usage from /proc/stat delta
            read -r _ u n s i io irq sirq st _ </proc/stat
            cpu_idle=$((i + io))
            cpu_total=$((u + n + s + i + io + irq + sirq + st))
            if [ "$prev_cpu_total" -gt 0 ] && [ "$cpu_total" -gt "$prev_cpu_total" ]; then
              diff_total=$((cpu_total - prev_cpu_total))
              diff_idle=$((cpu_idle - prev_cpu_idle))
              cpu_pct=$(((diff_total - diff_idle) * 100 / diff_total))
            else
              cpu_pct=0
            fi
            prev_cpu_total=$cpu_total
            prev_cpu_idle=$cpu_idle
            set_var cpu "󰘚 ''${cpu_pct}%"
            read -r load1 load5 load15 _ </proc/loadavg
            read -r up_raw _ </proc/uptime
            up_s=''${up_raw%%.*}
            up_d=$((up_s / 86400))
            up_h=$(((up_s % 86400) / 3600))
            up_m=$(((up_s % 3600) / 60))
            if [ "$up_d" -gt 0 ]; then
              up_str="''${up_d}d ''${up_h}h ''${up_m}m"
            elif [ "$up_h" -gt 0 ]; then
              up_str="''${up_h}h ''${up_m}m"
            else
              up_str="''${up_m}m"
            fi
            set_var cpu_tooltip "$(printf 'Load: %s %s %s\nUptime: %s' "$load1" "$load5" "$load15" "$up_str")"
            set_var clock_tooltip "$(printf '%(%A, %B %d, %Y)T' -1)"
            update_battery_tooltip
            if [ "$cpu_pct" -ge 90 ]; then
              set_class cpu critical
            elif [ "$cpu_pct" -ge 70 ]; then
              set_class cpu warning
            else
              set_class cpu ""
            fi

            # Memory usage from /proc/meminfo
            read -r mem_pct mem_used_gib mem_avail_gib mem_cache_gib mem_total_gib swap_used_gib swap_total_gib < <(awk '
              /^MemTotal:/     { total = $2 }
              /^MemAvailable:/ { avail = $2 }
              /^Buffers:/      { buffers = $2 }
              /^Cached:/       { cached = $2 }
              /^SReclaimable:/ { srecl = $2 }
              /^SwapTotal:/    { stotal = $2 }
              /^SwapFree:/     { sfree = $2 }
              END {
                used = total - avail
                pct = (total > 0) ? int(used * 100 / total + 0.5) : 0
                cache = buffers + cached + srecl
                sused = stotal - sfree
                printf "%d %.1f %.1f %.1f %.1f %.1f %.1f\n",
                  pct, used / 1048576, avail / 1048576, cache / 1048576,
                  total / 1048576, sused / 1048576, stotal / 1048576
              }
            ' /proc/meminfo)
            set_var memory "󰍛 ''${mem_pct}%"
            mem_tip=$(printf 'RAM: %s / %s GiB\nAvailable: %s GiB\nCached: %s GiB' \
              "$mem_used_gib" "$mem_total_gib" "$mem_avail_gib" "$mem_cache_gib")
            if [ "$swap_total_gib" != "0.0" ]; then
              mem_tip=$(printf '%s\nSwap: %s / %s GiB' "$mem_tip" "$swap_used_gib" "$swap_total_gib")
            fi
            set_var memory_tooltip "$mem_tip"
            if [ "$mem_pct" -ge 90 ]; then
              set_class memory critical
            elif [ "$mem_pct" -ge 70 ]; then
              set_class memory warning
            else
              set_class memory ""
            fi

            # Temperature (shared with waybar)
            temp_out=$(${lib.getExe temp})
            set_var temp "$(jq -r .text <<<"$temp_out")"
            set_var temp_tooltip "$(jq -r .tooltip <<<"$temp_out")"
            set_class temp "$(jq -r '.class // ""' <<<"$temp_out")"

            # GPU (shared with waybar; ironbar tooltips are plain text)
            snapshot=$(${lib.getExe gpu})
            set_var gpu "$(jq -r .text <<<"$snapshot")"
            set_var gpu_tooltip "$(strip_markup "$snapshot")"
            set_class gpu "$(jq -r '.class // ""' <<<"$snapshot")"
          '';
        };

        # Its own unit rather than a slow branch of the one above: the fetch
        # has a 10s curl timeout, and the GPU reading must not wait on it.
        ironbar-weather = varsService {
          name = "weather";
          interval = 900;
          body = ''
            ${lib.getExe weatherPush}
          '';
        };
      };
    };
}
