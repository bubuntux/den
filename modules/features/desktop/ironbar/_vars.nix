{
  pkgs,
  lib,
  h,
  ironbar,
  installedSessions,
  gpu,
  temp,
  scripts,
}:
{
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

    declare -A _prev_cls=()
    set_class() {
      local module="$1" cls="$2"
      if [ "''${_prev_cls[$module]+set}" = "set" ] && [ "''${_prev_cls[$module]}" = "$cls" ]; then
        return 0
      fi
      _prev_cls[$module]="$cls"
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
      for i in ${lib.concatMapStringsSep " " toString scripts.scratchpadSlots}; do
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
      for i in ${lib.concatMapStringsSep " " toString scripts.alertSlots}; do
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

    # Event listener: UPower DisplayDevice (handles AC plug/unplug and
    # firmware-only charge-state transitions that do not emit udev events)
    (
      while :; do
        dbus-monitor --system --profile \
          "type='signal',interface='org.freedesktop.DBus.Properties',path='/org/freedesktop/UPower/devices/DisplayDevice'" \
          2>/dev/null | while IFS= read -r line; do
            case "$line" in
              *PropertiesChanged*)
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
    tz_path=$(readlink -f /etc/localtime 2>/dev/null || true)
    tz_name=''${tz_path##*/zoneinfo/}
    date_line=$(printf '%(%A, %B %d, %Y)T' -1)
    if [ -n "$tz_name" ] && [ "$tz_name" != "$tz_path" ]; then
      tz_line=$(printf '%s (%(%Z)T)' "$tz_name" -1)
    else
      tz_line=$(printf '%(%Z)T' -1)
    fi
    if [ "''${#tz_line}" -lt "''${#date_line}" ]; then
      tz_pad=$(((''${#date_line} - ''${#tz_line}) / 2))
      tz_line=$(printf '%*s%s' "$tz_pad" "" "$tz_line")
    elif [ "''${#date_line}" -lt "''${#tz_line}" ]; then
      date_pad=$(((''${#tz_line} - ''${#date_line}) / 2))
      date_line=$(printf '%*s%s' "$date_pad" "" "$date_line")
    fi
    set_var clock_tooltip "$(printf '%s\n%s' "$date_line" "$tz_line")"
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
}
