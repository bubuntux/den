{ self, ... }:
{
  # Readings shared across bar renderers so waybar and ironbar cannot drift into
  # showing different numbers -- a function of pkgs rather than a module, since
  # both renderers only want the derivations.
  flake.lib.barScripts =
    pkgs: colors:
    let
      # Base16 semantic slots from Stylix's palette. Pango markup cannot
      # reference CSS colour names, so the widget takes the hex literals.
      # Colour here means vendor and nothing else -- load is an underline.
      # AMD is peach/orange (base09) rather than red (base08): red is alert-only.
      gpuVendorColors = {
        nvidia = colors.base0B; # @green
        intel = colors.base0D; # @blue
        amd = colors.base09; # @peach
        unknown = colors.base05; # @text
      };

      # Empty shared object placed ahead of DT_RUNPATH via LD_LIBRARY_PATH when
      # an NVIDIA dGPU is in PCI D3cold so nvtop's dlopen/dlsym skips NVML
      # without waking the card, while still reporting integrated GPUs.
      nvmlStub =
        pkgs.runCommand "nvml-stub"
          {
            nativeBuildInputs = [ pkgs.stdenv.cc ];
          }
          ''
            mkdir -p "$out/lib"
            "$CC" -shared -o "$out/lib/libnvidia-ml.so.1" -x c /dev/null
            ln -s libnvidia-ml.so.1 "$out/lib/libnvidia-ml.so"
          '';
    in
    {
      # One widget for however many GPUs the host has, of whatever make: nvtop
      # emits one JSON shape for every backend, so katara's APU, zuko's hybrid
      # pair and a discrete card all share this code path.
      gpu = pkgs.writeShellApplication {
        name = "bar-gpu";
        runtimeInputs = [
          pkgs.jq
          (self.lib.nvtop pkgs)
        ];
        text = ''
          nvidia_found=false
          nvidia_all_suspended=true
          for dev in /sys/bus/pci/devices/*; do
            [ -r "$dev/vendor" ] && [ -r "$dev/class" ] && [ -r "$dev/power/runtime_status" ] || continue
            if [ "$(<"$dev/vendor")" = "0x10de" ]; then
              case "$(<"$dev/class")" in
                0x03*)
                  nvidia_found=true
                  if [ "$(<"$dev/power/runtime_status")" != "suspended" ]; then
                    nvidia_all_suspended=false
                    break
                  fi
                  ;;
              esac
            fi
          done

          cooldown="''${XDG_RUNTIME_DIR:-/tmp}/bar-gpu-nv-cooldown"
          skip_nvml=false
          if [ "$nvidia_found" = true ]; then
            if [ "$nvidia_all_suspended" = true ]; then
              skip_nvml=true
            else
              until_ts=""
              [ -r "$cooldown" ] && read -r until_ts <"$cooldown" || true
              if [[ "$until_ts" =~ ^[0-9]+$ ]] && [ "$EPOCHSECONDS" -lt "$until_ts" ]; then
                skip_nvml=true
              fi
            fi
          fi

          nvtop_gpus='[]'
          if [ "$skip_nvml" = true ]; then
            snapshot=$(LD_LIBRARY_PATH="${nvmlStub}/lib''${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}" nvtop -s 2>/dev/null) || snapshot=""
          else
            snapshot=$(nvtop -s 2>/dev/null) || snapshot=""
          fi
          if [ -n "$snapshot" ]; then
            # .processes is every GPU client with its full cmdline. Not for a bar.
            nvtop_gpus=$(jq -c 'map(del(.processes))' <<<"$snapshot") || nvtop_gpus='[]'
            # When an active NVIDIA card reads 0% util, pause NVML polling for
            # 30s across all bar outputs so RTD3 gets uninterrupted silence to
            # enter D3cold instead of having its idle timer reset every 5s.
            if [ "$nvidia_found" = true ] && [ "$skip_nvml" = false ]; then
              if jq -e '
                [ .[]
                  | select((.device_name // "") | ascii_downcase | test("nvidia|geforce|quadro|tesla"))
                  | ((.gpu_util | tostring | capture("(?<n>[0-9]+(\\.[0-9]+)?)") | .n | tonumber) // 0)
                ] | length > 0 and all(. == 0)
              ' <<<"$nvtop_gpus" >/dev/null 2>&1; then
                printf '%s\n' "$((EPOCHSECONDS + 30))" >"$cooldown" 2>/dev/null || true
              else
                : >"$cooldown" 2>/dev/null || true
              fi
            fi
          fi

          jq -nc --argjson nvtop "$nvtop_gpus" \
                 --argjson colors '${builtins.toJSON gpuVendorColors}' '
            # nvtop reports every value unit-suffixed ("47C", "5W"), and "N/A"
            # wherever a backend has no such sensor -- Intel reports no power.
            def num: (tostring | capture("(?<n>[0-9]+(\\.[0-9]+)?)") | .n | tonumber) // 0;
            def mib: (. / 1048576 | floor);

            # The reported name is all there is to go on: nvtop says "AMD Radeon
            # 780M Graphics", "Intel Alderlake_p", or whatever NVML hands over,
            # which leads with "NVIDIA". Checked most- to least-specific.
            def vendor: ascii_downcase
              | if   test("nvidia|geforce|quadro|tesla") then "nvidia"
                elif test("intel")                       then "intel"
                elif test("amd|radeon")                  then "amd"
                else "unknown" end;

            ($nvtop | map({
              name:     (.device_name // "GPU"),
              util:     (.gpu_util   | num),
              clock:    (.gpu_clock  | num),
              temp:     (.temp       | num),
              power:    (.power_draw | num),
              has_vram: (.mem_util != null),
              used:     (.mem_used   | num),
              total:    (.mem_total  | num),
            }))
            | map(. + { color: ($colors[.name | vendor] // $colors.unknown) }) as $gpus
            | ($gpus | map(select(.util > 0))) as $busy
            | ($busy | map(.util) | max // 0) as $peak
            | if $busy == [] then { text: "", tooltip: "" } else {
                # Markup, so device names have to be escaped -- waybar renders
                # both the label and the tooltip through Pango.
                # The icon goes inside the span, so each GPU is one unit in one
                # colour. A single shared icon would have to take one vendor
                # colour and would then contradict the reading beside it.
                # (No apostrophes in here: the jq program is shell single-quoted.)
                text: ($busy
                  | map("<span color=\"\(.color)\">󰢮 \(.util)%</span>")
                  | join(" ")),
                # Every GPU, not just the busy ones: an idle card still has a
                # temperature worth reading.
                tooltip: ($gpus | map(
                  "<span color=\"\(.color)\">\(.name | @html)</span>"
                  + "\n󰢮 \(.util)%"
                  + (if .clock > 0 then "  󰓅 \(.clock) MHz" else "" end)
                  + (if .temp > 0 then "  󰔏 \(.temp)°C" else "" end)
                  + (if .power > 0 then "  󱐋 \(.power) W" else "" end)
                  + (if .has_vram and .total > 0 then "\n󰍛 \(.used | mib)MiB / \(.total | mib)MiB" else "" end)
                ) | join("\n\n")),
                class: (if $peak >= 90 then "critical"
                        elif $peak >= 70 then "warning"
                        else "" end),
              } end
          '
        '';
      };

      weather =
        let
          weatherColors = {
            subtext = colors.base04;
            teal = colors.base0C;
            blue = colors.base0D;
            yellow = colors.base0A;
            peach = colors.base09;
            red = colors.base08;
          };
        in
        pkgs.writeShellApplication {
          name = "bar-weather";
          runtimeInputs = with pkgs; [
            curl
            jq
            coreutils
            util-linux
          ];
          text = ''
            unit="''${1:-f}"
            cache="/tmp/bar-weather-cache.json"
            max_age=840  # 14 minutes (just under the 15min interval)
            fallback='{"text": "", "tooltip": ""}'

            cache_valid() {
              [ -f "$cache" ] \
                && [ "$(( $(date +%s) - $(stat -c %Y "$cache") ))" -le "$max_age" ] \
                && jq -e '.current and .hourly and .daily' "$cache" >/dev/null 2>&1
            }

            if ! cache_valid; then
              (
                flock -w 15 9 || true
                if ! cache_valid; then
                  location=$(curl -sf --max-time 5 "http://ip-api.com/json/?fields=lat,lon,city" || true)
                  if [ -n "$location" ]; then
                    lat=$(jq -r '.lat' <<<"$location")
                    lon=$(jq -r '.lon' <<<"$location")
                    city=$(jq -r '.city' <<<"$location")
                    weather=$(curl -sf --max-time 10 \
                      "https://api.open-meteo.com/v1/forecast?latitude=$lat&longitude=$lon&timezone=auto&forecast_days=3&temperature_unit=celsius&wind_speed_unit=kmh&current=temperature_2m,apparent_temperature,is_day,weather_code,wind_speed_10m,wind_direction_10m,relative_humidity_2m&hourly=temperature_2m,weather_code,precipitation_probability,is_day&daily=weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max,uv_index_max,sunrise,sunset" || true)
                    if [ -n "$weather" ]; then
                      jq --arg city "$city" '. + {city: $city}' <<<"$weather" > "$cache.tmp"
                      mv "$cache.tmp" "$cache"
                    fi
                  fi
                fi
              ) 9>/tmp/bar-weather.lock
            fi

            if [ ! -f "$cache" ] || ! jq -e '.current and .hourly and .daily' "$cache" >/dev/null 2>&1; then
              echo "$fallback"
              exit 0
            fi

            jq -nc --slurpfile raw "$cache" \
              --arg unit "$unit" \
              --argjson c '${builtins.toJSON weatherColors}' '
              $raw[0] as $d |

              def icon($code; $day):
                if   $code == 0 or $code == 1 then (if $day == 0 then "󰖔" else "󰖙" end)
                elif $code == 2               then (if $day == 0 then "󰼱" else "󰖕" end)
                elif $code == 3               then "󰖐"
                elif $code == 45 or $code == 48 then "󰖑"
                elif $code == 51 or $code == 53 or $code == 55 or $code == 56 or $code == 57 then "󰖗"
                elif $code == 61 or $code == 63 or $code == 65 or $code == 66 or $code == 67
                  or $code == 80 or $code == 81 or $code == 82 then "󰖖"
                elif $code == 71 or $code == 73 or $code == 75 or $code == 77
                  or $code == 85 or $code == 86 then "󰖘"
                elif $code == 95 or $code == 96 or $code == 99 then "󰖓"
                else "󰖐" end;

              def desc($code):
                if   $code == 0               then "Clear"
                elif $code == 1               then "Mainly clear"
                elif $code == 2               then "Partly cloudy"
                elif $code == 3               then "Overcast"
                elif $code == 45 or $code == 48 then "Fog"
                elif $code == 51 or $code == 53 or $code == 55 then "Drizzle"
                elif $code == 56 or $code == 57 then "Freezing drizzle"
                elif $code == 61 or $code == 63 or $code == 65 then "Rain"
                elif $code == 66 or $code == 67 then "Freezing rain"
                elif $code == 71 or $code == 73 or $code == 75 then "Snow"
                elif $code == 77              then "Snow grains"
                elif $code == 80 or $code == 81 or $code == 82 then "Rain showers"
                elif $code == 85 or $code == 86 then "Snow showers"
                elif $code == 95              then "Thunderstorm"
                elif $code == 96 or $code == 99 then "Thunderstorm with hail"
                else "Unknown" end;

              def compass($deg):
                ["N", "NE", "E", "SE", "S", "SW", "W", "NW"][((($deg // 0) + 22.5) / 45 | floor) % 8];

              def padl($w): tostring | if length < $w then (" " * ($w - length)) + . else . end;
              def padr($w): tostring | if length < $w then . + (" " * ($w - length)) else . end;

              def hour12($iso):
                ($iso[11:13] | tonumber) as $h
                | if   $h == 0  then "12 AM"
                  elif $h < 12  then "\($h) AM"
                  elif $h == 12 then "12 PM"
                  else "\($h - 12) PM" end;

              def rain_color($p): if ($p // 0) >= 30 then $c.blue else $c.subtext end;
              def uv_color($u):
                if   ($u // 0) >= 8 then $c.red
                elif ($u // 0) >= 6 then $c.peach
                elif ($u // 0) >= 3 then $c.yellow
                else $c.subtext end;

              def conv_t($v; $u): if $u == "c" then ($v | round) else ($v * 9 / 5 + 32 | round) end;
              def conv_w($v; $u): if $u == "c" then ($v | round) else ($v * 0.621371 | round) end;

              def render($u):
                (if $u == "c" then "°C" else "°F" end) as $tu
                | (if $u == "c" then "km/h" else "mph" end) as $wu
                | ($d.city // "") as $city
                | ($d.current.weather_code // 0) as $cur_code
                | ($d.current.is_day // 1) as $cur_day
                | icon($cur_code; $cur_day) as $cur_icon
                | desc($cur_code) as $cur_desc
                | conv_t($d.current.temperature_2m // 0; $u) as $cur_t
                | conv_t($d.current.apparent_temperature // $d.current.temperature_2m // 0; $u) as $feels
                | conv_w($d.current.wind_speed_10m // 0; $u) as $wind
                | compass($d.current.wind_direction_10m) as $wdir
                | ($d.current.relative_humidity_2m // 0 | round) as $hum
                | conv_t($d.daily.temperature_2m_max[0] // 0; $u) as $hi
                | conv_t($d.daily.temperature_2m_min[0] // 0; $u) as $lo
                | ($d.daily.uv_index_max[0] // 0 | round) as $uv
                | (($d.daily.sunrise[0] // "")[11:16]) as $sunrise
                | (($d.daily.sunset[0] // "")[11:16]) as $sunset
                | ($d.hourly.time | to_entries | map(select(.value > ($d.current.time // ""))) | .[0].key // 0) as $hstart
                | ([0, 3, 6, 9, 12, 15] | map($hstart + .) | map(
                    . as $i
                    | if ($d.hourly.time[$i] // null) == null then "" else
                        ($d.hourly.precipitation_probability[$i] // 0 | round) as $pop
                        | "<span size=\"small\" color=\"\($c.subtext)\">\(hour12($d.hourly.time[$i]))</span>\n"
                          + "<span size=\"large\">\(icon($d.hourly.weather_code[$i] // 0; $d.hourly.is_day[$i] // 1))</span>\n"
                          + "<b>\(conv_t($d.hourly.temperature_2m[$i] // 0; $u))°</b>\n"
                          + "<span size=\"small\" color=\"\(rain_color($pop))\">\($pop)%</span>"
                      end
                  )) as $hrs
                | ([range(0; ($d.daily.time | length))] | map(
                    . as $i
                    | (if $i == 0 then "Today" else ($d.daily.time[$i] | strptime("%Y-%m-%d") | strftime("%a")) end) as $day_name
                    | ($d.daily.precipitation_probability_max[$i] // 0 | round) as $dpop
                    | conv_t($d.daily.temperature_2m_min[$i] // 0; $u) as $dlo
                    | conv_t($d.daily.temperature_2m_max[$i] // 0; $u) as $dhi
                    | "\($day_name | padr(6))  \(icon($d.daily.weather_code[$i] // 0; 1))  "
                      + "<span color=\"\(rain_color($dpop))\">\($dpop | padl(3))%</span>    "
                      + "\($dlo | padl(3))° <span color=\"\($c.subtext)\">───</span> \($dhi | padl(3))°"
                  ) | join("\n")) as $daily_rows
                | {
                    text: "\($cur_icon) \($cur_t)\($tu)",
                    tooltip: "\($cur_desc) · \($city)\nFeels \($feels)\($tu) · ↑\($hi)° ↓\($lo)°\n󰖝 \($wind) \($wu) \($wdir) · 󰖎 \($hum)% · UV \($uv)",
                    popup: {
                      hero: "<span size=\"x-large\" weight=\"bold\" color=\"\($c.teal)\">\($cur_icon) \($cur_t)\($tu)</span>",
                      meta: "<b>\($cur_desc)</b>\n<span color=\"\($c.subtext)\">\($city | @html) · Feels \($feels)\($tu)</span>",
                      metrics: "<span color=\"\($c.peach)\">↑ \($hi)°</span>  <span color=\"\($c.blue)\">↓ \($lo)°</span>   󰖝 \($wind) \($wu) \($wdir)   󰖎 \($hum)%\n<span color=\"\($c.subtext)\">󰖜 \($sunrise)  󰖛 \($sunset)</span>   <span color=\"\(uv_color($uv))\">󰖙 UV \($uv)</span>",
                      h0: $hrs[0],
                      h1: $hrs[1],
                      h2: $hrs[2],
                      h3: $hrs[3],
                      h4: $hrs[4],
                      h5: $hrs[5],
                      daily: $daily_rows
                    }
                  };

              if   $unit == "c"    then (render("c") | {text, tooltip})
              elif $unit == "both" then {c: render("c"), f: render("f")}
              else                      (render("f") | {text, tooltip})
              end
            '
          '';
        };

      backlight = pkgs.writeShellApplication {
        name = "bar-backlight";
        runtimeInputs = with pkgs; [
          coreutils
          brightnessctl
          jq
        ];
        text = ''
          # Only show on battery
          on_battery=false
          for ps in /sys/class/power_supply/BAT*; do
            [ -d "$ps" ] || continue
            status=$(cat "$ps/status" 2>/dev/null)
            if [ "$status" = "Discharging" ]; then
              on_battery=true
              break
            fi
          done

          if [ "$on_battery" = false ]; then
            echo '{"text": "", "tooltip": ""}'
            exit 0
          fi

          percent=$(brightnessctl -m | cut -d',' -f4 | tr -d '%')
          if [ "$percent" -lt 34 ]; then
            icon="󰃞"
          elif [ "$percent" -lt 67 ]; then
            icon="󰃟"
          else
            icon="󰃠"
          fi

          jq -nc --arg text "$icon" --arg tooltip "''${percent}%" \
            '{text: $text, tooltip: $tooltip}'
        '';
      };

      backlightDown = pkgs.writeShellApplication {
        name = "bar-backlight-down";
        runtimeInputs = [ pkgs.brightnessctl ];
        text = ''
          max=$(brightnessctl max)
          min=$((max * 5 / 100))
          current=$(brightnessctl get)
          step=$((max * 5 / 100))
          target=$((current - step))
          if [ "$target" -lt "$min" ]; then
            target=$min
          fi
          brightnessctl set "$target"
        '';
      };

      temp = pkgs.writeShellApplication {
        name = "bar-temp";
        runtimeInputs = with pkgs; [
          coreutils
          gnugrep
          gnused
          jq
        ];
        text = ''
          # Print a friendly name for an hwmon driver; unknown drivers keep
          # their raw name so a new machine still shows something useful.
          sensor_name() {
            case "$1" in
              coretemp|k10temp|zenpower|cpu_thermal) echo "CPU" ;;
              amdgpu)         echo "AMD GPU" ;;
              nouveau)        echo "NVIDIA GPU" ;;
              i915|xe)        echo "Intel GPU" ;;
              nvme)           echo "NVMe" ;;
              spd5118|jc42)   echo "Memory" ;;
              dell_smm|thinkpad) echo "Board" ;;
              iwlwifi*)       echo "WiFi" ;;
              acpitz)         echo "ACPI" ;;
              *)              echo "$1" ;;
            esac
          }

          # CPU sensors come from different drivers per platform: coretemp on
          # Intel, k10temp/zenpower on AMD, cpu_thermal on ARM. acpitz is the
          # last resort — it reports a board sensor rather than the die.
          cpu_hwmon=""
          for driver in coretemp k10temp zenpower cpu_thermal acpitz; do
            for hwmon in /sys/class/hwmon/hwmon*; do
              [ -r "$hwmon/name" ] || continue
              read -r hw_name <"$hwmon/name" 2>/dev/null || continue
              if [ "$hw_name" = "$driver" ]; then
                cpu_hwmon="$hwmon"
                break 2
              fi
            done
          done

          # The bar shows the die/package reading; per-core sensors and every
          # other device go in the tooltip.
          cpu_input=""
          for preferred in Tdie Package Tctl CPU; do
            for label_file in "$cpu_hwmon"/temp*_label; do
              [ -r "$label_file" ] || continue
              read -r label <"$label_file" 2>/dev/null || continue
              # Prefix match, so "Package id 0" matches "Package"
              if [ "''${label#"$preferred"}" != "$label" ]; then
                cpu_input="''${label_file%_label}_input"
                break 2
              fi
            done
          done
          # Unlabeled drivers (acpitz, cpu_thermal) expose a single temp1_input
          if [ -z "$cpu_input" ] && [ -n "$cpu_hwmon" ]; then
            cpu_input="$cpu_hwmon/temp1_input"
          fi

          if [ -z "$cpu_input" ] || [ ! -r "$cpu_input" ] || ! read -r raw_cpu <"$cpu_input" 2>/dev/null; then
            echo '{"text": "󰔏 N/A", "tooltip": "No CPU temperature sensor found"}'
            exit 0
          fi

          cpu_c=$((raw_cpu / 1000))
          tooltip="CPU: ''${cpu_c}°C"

          # Remaining sensors on the CPU chip: per-core on Intel, Tccd* on AMD
          for label_file in "$cpu_hwmon"/temp*_label; do
            [ -r "$label_file" ] || continue
            input_file="''${label_file%_label}_input"
            [ "$input_file" = "$cpu_input" ] && continue
            [ -r "$input_file" ] || continue
            read -r lbl <"$label_file" 2>/dev/null || continue
            read -r val <"$input_file" 2>/dev/null || continue
            tooltip="$tooltip"$'\n'"  $lbl: $((val / 1000))°C"
          done

          # Every other hwmon device that reports a temperature
          for hwmon in /sys/class/hwmon/hwmon*; do
            [ "$hwmon" = "$cpu_hwmon" ] && continue
            [ -r "$hwmon/name" ] || continue
            read -r hw_name <"$hwmon/name" 2>/dev/null || continue
            device=$(sensor_name "$hw_name")
            for input_file in "$hwmon"/temp*_input; do
              [ -r "$input_file" ] || continue
              read -r val <"$input_file" 2>/dev/null || continue
              label_file="''${input_file%_input}_label"
              if [ -r "$label_file" ] && read -r lbl <"$label_file" 2>/dev/null; then
                name="$device $lbl"
              else
                name="$device"
              fi
              tooltip="$tooltip"$'\n'"$name: $((val / 1000))°C"
            done
          done

          # Thermal zones cover sensors with no hwmon entry (WiFi, skin, charger)
          for zone_dir in /sys/class/thermal/thermal_zone*; do
            [ -r "$zone_dir/type" ] && [ -r "$zone_dir/temp" ] || continue
            read -r type <"$zone_dir/type" 2>/dev/null || continue
            # Skip zones already reported through hwmon and generic sensors
            case "$type" in
              acpitz|x86_pkg_temp|TCPU|TCPU_PCI|INT3400*|SEN*) continue ;;
            esac
            read -r val <"$zone_dir/temp" 2>/dev/null || continue
            case "$type" in
              TSKN) name="Skin" ;;
              TMEM) name="Memory" ;;
              CHRG) name="Charger" ;;
              *)    name=$(sensor_name "$type") ;;
            esac
            tooltip="$tooltip"$'\n'"$name: $((val / 1000))°C"
          done

          # Determine warning class
          class=""
          if [ "$cpu_c" -ge 80 ]; then
            class="critical"
          elif [ "$cpu_c" -ge 60 ]; then
            class="warning"
          fi

          jq -nc --arg text "󰔏 ''${cpu_c}°C" --arg tooltip "$tooltip" --arg class "$class" \
            '{text: $text, tooltip: $tooltip, class: $class}'
        '';
      };
    };
}
