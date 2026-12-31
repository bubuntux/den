{
  pkgs,
  lib,
  ironbar,
  barFont,
  installedSessions,
  weather,
}:
let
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

  scratchpadSlots = lib.range 0 7;
  alertSlots = lib.range 0 5;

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
in
{
  inherit
    weatherPopupKeys
    scratchpadSlots
    alertSlots
    weatherPush
    weatherRefresh
    powerProfileSet
    powerProfileCycle
    scratchpadFocus
    alertAction
    worldClock
    ;
}
