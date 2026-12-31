{
  pkgs,
  lib,
  installedSessions,
  backlightDown,
  scripts,
}:
let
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

  mkWeatherModule = unit: {
    type = "custom";
    name = "weather-${unit}";
    class = "weather";
    show_if = "#weather_${unit}";
    tooltip = "#weather_tooltip_${unit}";
    on_click_right = lib.getExe scripts.weatherRefresh;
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
                on_click = "!${lib.getExe scripts.weatherRefresh}";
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
in
{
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
    lib.concatMap (u: map (k: lib.nameValuePair "weather_${u}_${k}" "") scripts.weatherPopupKeys) [
      "c"
      "f"
    ]
    ++ map (i: lib.nameValuePair "sp_${toString i}" "") scripts.scratchpadSlots
    ++ map (i: lib.nameValuePair "alert_${toString i}" "") scripts.alertSlots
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
              on_click = "!${lib.getExe scripts.scratchpadFocus} ${toString i}";
            }) scripts.scratchpadSlots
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
                on_click = "!${lib.getExe scripts.alertAction} logs ${toString i}";
              }
              {
                type = "button";
                class = "alert-action";
                label = "󰑓";
                on_click = "!${lib.getExe scripts.alertAction} restart ${toString i}";
              }
            ];
          }) scripts.alertSlots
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
      on_click_right = lib.getExe scripts.worldClock;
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
      on_click_right = lib.getExe scripts.powerProfileCycle;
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
              on_click = "!${lib.getExe scripts.powerProfileSet} power-saver";
            }
            {
              type = "button";
              name = "pp-balanced";
              class = "pp-item";
              justify = "left";
              label = "#pp_label_balanced";
              on_click = "!${lib.getExe scripts.powerProfileSet} balanced";
            }
            {
              type = "button";
              name = "pp-performance";
              class = "pp-item";
              justify = "left";
              show_if = "#pp_has_perf";
              label = "#pp_label_performance";
              on_click = "!${lib.getExe scripts.powerProfileSet} performance";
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
}
