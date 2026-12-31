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
          case "$next" in
            performance) icon="󰓅" ;;
            balanced)    icon="󰾅" ;;
            power-saver) icon="󰾆" ;;
            *)           icon="" ;;
          esac
          ${ironbar} var set power_profile "$icon" >/dev/null 2>&1 || true
          ${ironbar} var set power_profile_tooltip "Power profile: $next" >/dev/null 2>&1 || true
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
          weather_c = "";
          weather_tooltip_c = "";
          weather_f = "";
          weather_tooltip_f = "";
          alerts = "";
          alerts_tooltip = "";
          privacy = "";
          privacy_tooltip = "";
          mic_active = "";
          gamemode = "";
          gamemode_tooltip = "";
          cpu = "";
          memory = "";
          memory_tooltip = "";
          temp = "";
          temp_tooltip = "";
          gpu = "";
          gpu_tooltip = "";
          on_battery = "";
          show_battery = "";
          power_profile = "";
          power_profile_tooltip = "";
        }
        // builtins.listToAttrs (
          lib.concatMap (u: map (k: lib.nameValuePair "weather_${u}_${k}" "") weatherPopupKeys) [
            "c"
            "f"
          ]
        );

        start =
          whereSupported { type = "workspaces"; }
          ++ whereSupported { type = "bindmode"; }
          ++ [
            {
              type = "label";
              name = "scratchpad";
              label = "#scratchpad";
              tooltip = "#scratchpad_tooltip";
              show_if = "#scratchpad";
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
            type = "label";
            name = "alerts";
            label = "#alerts";
            tooltip = "#alerts_tooltip";
            show_if = "#alerts";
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
            type = "label";
            name = "power-profile";
            label = "#power_profile";
            tooltip = "#power_profile_tooltip";
            show_if = "#power_profile";
            on_click_left = lib.getExe powerProfileCycle;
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
            }

            update_scratchpad() {
              local sp_out
              sp_out=$(swaymsg -t get_tree 2>/dev/null | jq -c '
                [ .. | select(.name? == "__i3_scratch")
                  | ((.floating_nodes // []) + (.nodes // []))[] ] as $nodes
                | ($nodes | length) as $n
                | if $n == 0 then { text: "", tooltip: "" }
                  else {
                    text: ((if $n == 1 then "󰖲" else "󰖯" end) + " \($n)"),
                    tooltip: ($nodes | map("\(.app_id // .window_properties.class // "window"): \(.name // "")") | join("\n"))
                  } end
              ' 2>/dev/null || echo '{"text":"","tooltip":""}')
              set_var scratchpad "$(jq -r .text <<<"$sp_out")"
              set_var scratchpad_tooltip "$(jq -r .tooltip <<<"$sp_out")"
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
              local sys_failed usr_failed alerts_out
              sys_failed=$(systemctl list-units --failed --output=json 2>/dev/null || echo '[]')
              usr_failed=$(systemctl --user list-units --failed --output=json 2>/dev/null || echo '[]')
              alerts_out=$(jq -nc --argjson s "$sys_failed" --argjson u "$usr_failed" '
                (($s | map("system: " + .unit)) + ($u | map("user: " + .unit))) as $all
                | if ($all | length) == 0 then { text: "", tooltip: "" }
                  else { text: "󰒏 \($all | length)", tooltip: ($all | join("\n")) } end
              ')
              set_var alerts "$(jq -r .text <<<"$alerts_out")"
              set_var alerts_tooltip "$(jq -r .tooltip <<<"$alerts_out")"
            }

            update_power_profile() {
              local profile
              profile=$(powerprofilesctl get 2>/dev/null || true)
              case "$profile" in
                performance) set_var power_profile "󰓅"; set_var power_profile_tooltip "Power profile: performance" ;;
                balanced)    set_var power_profile "󰾅"; set_var power_profile_tooltip "Power profile: balanced" ;;
                power-saver) set_var power_profile "󰾆"; set_var power_profile_tooltip "Power profile: power-saver" ;;
                *)           set_var power_profile "";  set_var power_profile_tooltip "" ;;
              esac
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
            if [ "$cpu_pct" -ge 90 ]; then
              set_class cpu critical
            elif [ "$cpu_pct" -ge 70 ]; then
              set_class cpu warning
            else
              set_class cpu ""
            fi

            # Memory usage from /proc/meminfo
            read -r mem_pct mem_used_gib mem_total_gib < <(awk '
              /^MemTotal:/     { total = $2 }
              /^MemAvailable:/ { avail = $2 }
              END {
                used = total - avail
                pct = (total > 0) ? int(used * 100 / total + 0.5) : 0
                printf "%d %.1f %.1f\n", pct, used / 1048576, total / 1048576
              }
            ' /proc/meminfo)
            set_var memory "󰍛 ''${mem_pct}%"
            set_var memory_tooltip "''${mem_used_gib}GiB / ''${mem_total_gib}GiB"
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
