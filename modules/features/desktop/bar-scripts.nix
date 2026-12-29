{ self, ... }:
{
  # Readings shared across bar renderers so waybar and ironbar cannot drift into
  # showing different numbers -- a function of pkgs rather than a module, since
  # both renderers only want the derivations.
  flake.lib.barScripts =
    pkgs:
    let
      # Catppuccin Mocha, mirroring the colour definitions in whichever bar
      # renders this. Pango markup cannot reference CSS colour names, so the
      # widget needs the literals. Colour here means vendor and nothing else --
      # load is an underline. AMD is peach rather than the red its brand
      # suggests: @red is what every alert in these bars uses.
      gpuVendorColors = {
        nvidia = "#a6e3a1"; # @green
        intel = "#89b4fa"; # @blue
        amd = "#fab387"; # @peach
        unknown = "#cdd6f4"; # @text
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

      weather = pkgs.writeShellApplication {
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

          # Fetch if cache is missing or stale, using flock to avoid duplicate fetches
          needs_fetch=false
          if [ ! -f "$cache" ]; then
            needs_fetch=true
          else
            age=$(( $(date +%s) - $(stat -c %Y "$cache") ))
            [ "$age" -gt "$max_age" ] && needs_fetch=true
          fi

          if [ "$needs_fetch" = true ]; then
            (
              flock -w 15 9 || true
              # Re-check inside lock (another instance may have fetched)
              if [ ! -f "$cache" ] || [ "$(( $(date +%s) - $(stat -c %Y "$cache") ))" -gt "$max_age" ]; then
                location=$(curl -sf --max-time 5 "http://ip-api.com/json/?fields=lat,lon,city" || true)
                if [ -n "$location" ]; then
                  lat=$(echo "$location" | jq -r '.lat')
                  lon=$(echo "$location" | jq -r '.lon')
                  city=$(echo "$location" | jq -r '.city')
                  weather=$(curl -sf --max-time 10 \
                    "https://api.open-meteo.com/v1/forecast?latitude=$lat&longitude=$lon&current=temperature_2m,weather_code,wind_speed_10m,relative_humidity_2m&temperature_unit=celsius&wind_speed_unit=kmh" || true)
                  if [ -n "$weather" ]; then
                    echo "$weather" | jq --arg city "$city" '. + {city: $city}' > "$cache.tmp"
                    mv "$cache.tmp" "$cache"
                  fi
                fi
              fi
            ) 9>/tmp/bar-weather.lock
          fi

          # Read cache
          if [ ! -f "$cache" ]; then
            echo "$fallback"
            exit 0
          fi

          data=$(cat "$cache")
          code=$(echo "$data" | jq -r '.current.weather_code')
          humidity=$(echo "$data" | jq -r '.current.relative_humidity_2m')
          city=$(echo "$data" | jq -r '.city')

          case $code in
            0)       icon="󰖙"; desc="Clear" ;;
            1)       icon="󰖙"; desc="Mainly clear" ;;
            2)       icon="󰖕"; desc="Partly cloudy" ;;
            3)       icon="󰖐"; desc="Overcast" ;;
            45|48)   icon="󰖑"; desc="Fog" ;;
            51|53|55) icon="󰖗"; desc="Drizzle" ;;
            56|57)   icon="󰖗"; desc="Freezing drizzle" ;;
            61|63|65) icon="󰖖"; desc="Rain" ;;
            66|67)   icon="󰖖"; desc="Freezing rain" ;;
            71|73|75) icon="󰖘"; desc="Snow" ;;
            77)      icon="󰖘"; desc="Snow grains" ;;
            80|81|82) icon="󰖖"; desc="Rain showers" ;;
            85|86)   icon="󰖘"; desc="Snow showers" ;;
            95)      icon="󰖓"; desc="Thunderstorm" ;;
            96|99)   icon="󰖓"; desc="Thunderstorm with hail" ;;
            *)       icon="󰖐"; desc="Unknown" ;;
          esac

          temp_c=$(echo "$data" | jq -r '.current.temperature_2m | round')
          wind_kmh=$(echo "$data" | jq -r '.current.wind_speed_10m | round')
          text_c="$icon ''${temp_c}°C"
          tip_c="$desc"$'\n'"$city"$'\n'"󰖙 ''${temp_c}°C  󰖝 ''${wind_kmh} km/h  󰖎 ''${humidity}%"

          temp_f=$(echo "$data" | jq -r '.current.temperature_2m | . * 9 / 5 + 32 | round')
          wind_mph=$(echo "$data" | jq -r '.current.wind_speed_10m * 0.621371 | round')
          text_f="$icon ''${temp_f}°F"
          tip_f="$desc"$'\n'"$city"$'\n'"󰖙 ''${temp_f}°F  󰖝 ''${wind_mph} mph  󰖎 ''${humidity}%"

          case "$unit" in
            c)
              jq -nc --arg text "$text_c" --arg tooltip "$tip_c" '{text: $text, tooltip: $tooltip}'
              ;;
            both)
              jq -nc \
                --arg tc "$text_c" --arg pc "$tip_c" \
                --arg tf "$text_f" --arg pf "$tip_f" \
                '{c: {text: $tc, tooltip: $pc}, f: {text: $tf, tooltip: $pf}}'
              ;;
            *)
              jq -nc --arg text "$text_f" --arg tooltip "$tip_f" '{text: $text, tooltip: $tooltip}'
              ;;
          esac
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
              if [ "$(cat "$hwmon/name")" = "$driver" ]; then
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
              [ -f "$label_file" ] || continue
              label=$(cat "$label_file")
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

          if [ -z "$cpu_input" ] || [ ! -r "$cpu_input" ]; then
            echo '{"text": "󰔏 N/A", "tooltip": "No CPU temperature sensor found"}'
            exit 0
          fi

          cpu_c=$(( $(cat "$cpu_input") / 1000 ))
          tooltip="CPU: ''${cpu_c}°C"

          # Remaining sensors on the CPU chip: per-core on Intel, Tccd* on AMD
          for label_file in "$cpu_hwmon"/temp*_label; do
            [ -f "$label_file" ] || continue
            input_file="''${label_file%_label}_input"
            [ "$input_file" = "$cpu_input" ] && continue
            [ -r "$input_file" ] || continue
            tooltip="$tooltip"$'\n'"  $(cat "$label_file"): $(( $(cat "$input_file") / 1000 ))°C"
          done

          # Every other hwmon device that reports a temperature
          for hwmon in /sys/class/hwmon/hwmon*; do
            [ "$hwmon" = "$cpu_hwmon" ] && continue
            [ -r "$hwmon/name" ] || continue
            device=$(sensor_name "$(cat "$hwmon/name")")
            for input_file in "$hwmon"/temp*_input; do
              [ -r "$input_file" ] || continue
              label_file="''${input_file%_input}_label"
              if [ -f "$label_file" ]; then
                name="$device $(cat "$label_file")"
              else
                name="$device"
              fi
              tooltip="$tooltip"$'\n'"$name: $(( $(cat "$input_file") / 1000 ))°C"
            done
          done

          # Thermal zones cover sensors with no hwmon entry (WiFi, skin, charger)
          for zone_dir in /sys/class/thermal/thermal_zone*; do
            [ -r "$zone_dir/type" ] || continue
            type=$(cat "$zone_dir/type")
            # Skip zones already reported through hwmon and generic sensors
            case "$type" in
              acpitz|x86_pkg_temp|TCPU|TCPU_PCI|INT3400*|SEN*) continue ;;
            esac
            case "$type" in
              TSKN) name="Skin" ;;
              TMEM) name="Memory" ;;
              CHRG) name="Charger" ;;
              *)    name=$(sensor_name "$type") ;;
            esac
            tooltip="$tooltip"$'\n'"$name: $(( $(cat "$zone_dir/temp") / 1000 ))°C"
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
