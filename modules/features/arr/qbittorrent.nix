{ self, ... }:
{
  flake.modules.nixos.qbittorrent =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      webuiPort = 8080;
      defaultSavePath = "/mnt/media/downloads";
      trackersURL = "https://raw.githubusercontent.com/ngosang/trackerslist/master/trackers_best.txt";
      # qbittorrent stores QTime via Qt's QSettings INI writer as an
      # `@Variant(<8 bytes BE>)` blob: 4-byte type id (0x0f = QMetaType::QTime)
      # followed by 4-byte msec-since-midnight. Generated literally here so
      # the scheduler start/end times survive the upstream module's full
      # conf rewrite at every service start.
      mkQTimeVariant =
        h: m:
        let
          hex2 =
            n:
            let
              s = lib.toLower (lib.toHexString n);
            in
            if builtins.stringLength s < 2 then "0${s}" else s;
          ms = h * 3600000 + m * 60000;
          b3 = ms / 16777216;
          b2 = (ms / 65536) - b3 * 256;
          b1 = (ms / 256) - (ms / 65536) * 256;
          b0 = ms - (ms / 256) * 256;
        in
        "@Variant(\\x00\\x00\\x00\\x0f\\x${hex2 b3}\\x${hex2 b2}\\x${hex2 b1}\\x${hex2 b0})";
    in
    {
      key = "den:nixos.qbittorrent";
      imports = with self.modules.nixos; [
        media-registry
        vpn-confinement
      ];

      den.media.services.qbittorrent = {
        port = webuiPort;
        # 0002 so files land 0664 / dirs 0775 -- combined with the setgid bit on
        # /mnt/media/*, radarr/sonarr (also in the media group) can rename files
        # out of qbittorrent's per-torrent subdirs after the download completes.
        # Default systemd umask 0022 strips group-write and breaks the handoff.
        umask = "0002";
        # Runs inside the wg netns, so the qbittorrent.wg alias and Caddy's
        # upstream both resolve to the namespace address rather than the bridge.
        namespace = "wg";
        inNamespace = true;
        # Active downloads + libtorrent disk caches have been observed near
        # 1.3 GB on appa. CPUWeight=50 -- pure background work, must yield to
        # streams.
        #
        # cpuQuota one core: hash checks and torrent rechecks are the most
        # reliable way to spike this service, and weight alone only helps under
        # contention. A hard cap prevents a recheck teaming up with an Immich
        # backfill / *arr scan to saturate every core.
        resources = {
          memoryHigh = "8%";
          memoryMax = "15%";
          cpuWeight = 50;
          ioWeight = 50;
          cpuQuota = "100%";
        };
      };

      services.qbittorrent = {
        enable = true;
        package = pkgs.unstable.qbittorrent-nox;
        # Exposure is handled by the vpn-confinement namespace's portMappings.
        openFirewall = false;
        inherit webuiPort;
        # NOTE: the upstream module rewrites qBittorrent.conf from this
        # attrset on every service start (ExecStartPre install -Dm600), so
        # any setting changed via the WebUI is lost on rebuild/reboot. To
        # make a preference persist, declare it here.
        serverConfig = {
          LegalNotice.Accepted = true;
          Core.AutoDeleteAddedTorrentFile = "IfAdded";
          BitTorrent = {
            MergeTrackersEnabled = true;
            Session = {
              Interface = "wg0";
              InterfaceName = "wg0";
              ReannounceWhenAddressChanged = true;
              LSDEnabled = false;
              MaxConnections = 250;
              MaxConnectionsPerTorrent = 50;
              QueueingSystemEnabled = false;
              PerformanceWarning = true;
              DefaultSavePath = defaultSavePath;
              # Avoid libtorrent 2.0 mmap page-cache bloat inside the 15% cgroup cap,
              # and limit async I/O threads on the five spinning HDDs.
              DiskIOType = "Posix";
              AsyncIOThreadsCount = 2;
              CheckingMemUsageSize = 64;
              PieceExtentAffinity = true;
              ResumeDataStorageType = "SQLite";
              SaveResumeDataInterval = 60;
              # The *arrs hardlink the wanted files out, so this only avoids
              # burning seed-tree space on junk that rides along.
              ExcludedFileNamesEnabled = true;
              ExcludedFileNames = lib.concatStringsSep ", " [
                # text/info/release metadata
                "*.txt"
                "*.info"
                "*.diz"
                "*.nfo"
                # hash / checksum / parity
                "*.sfv"
                "*.md5"
                "*.sha1"
                "*.par2"
                # web bait
                "*.url"
                "*.html"
                "*.htm"
                "*.lnk"
                "*.link"
                # executables / scripts
                "*.exe"
                "*.bat"
                "*.sh"
                "*.scr"
                # archives & multi-part archives
                "*.rar"
                "*.r[0-9][0-9]"
                "*.part*.rar"
                "*.zip"
                "*.7z"
                "*.tar"
                "*.gz"
                "*.lzh"
                "*.arj"
                "*.lz"
                "*.iso"
                "*.001"
                # images
                "*.jpg"
                "*.jpeg"
                "*.png"
                "*.gif"
                "*.bmp"
                "*.webp"
                # samples
                "*sample*"
                # macOS / Windows cruft
                ".DS_Store"
                "Thumbs.db"
                "__MACOSX/*"
                "*.AppleDouble"
              ];
              # AutoTMM on by default; relocate files when the torrent's
              # category, category save path, or default save path change.
              DisableAutoTMMByDefault = false;
              DisableAutoTMMTriggers = {
                CategoryChanged = false;
                DefaultSavePathChanged = false;
                CategorySavePathChanged = false;
              };
              # Append trackers fetched from a public list to all new
              # public torrents. Setting the URL alone isn't enough --
              # AddTrackersFromURLEnabled is the master toggle.
              AddTrackersFromURLEnabled = true;
              AdditionalTrackersURL = trackersURL;
              # Alt upload cap = 1 MiB/s (KiB/s in conf), gated by the
              # bandwidth scheduler below to 9:00-18:00 Mon-Fri. DL=0
              # is qbittorrent's sentinel for "unlimited" -- the default
              # would otherwise be 10 KiB/s, which throttles downloads
              # too during the window.
              BandwidthSchedulerEnabled = true;
              AlternativeGlobalUPSpeedLimit = 1024;
              AlternativeGlobalDLSpeedLimit = 0;
              # Fallback share limits for torrents without per-indexer goals
              # from the *arrs (30 days or 2.0 ratio, then stop seeding).
              GlobalMaxRatio = 2;
              GlobalMaxSeedingMinutes = 43200;
              ShareLimitAction = "Stop";
            };
          };
          Preferences = {
            Connection.UPnP = false;
            Downloads.UseIncompleteExtension = true;
            General.StatusbarExternalIPDisplayed = true;
            Scheduler = {
              days = "Weekday";
              start_time = mkQTimeVariant 9 0;
              end_time = mkQTimeVariant 18 0;
            };
            WebUI = {
              # Let the qbittorrent-natpmp sidecar update listen_port via the
              # Web API without credentials. Safe because the WebUI only binds
              # inside the wg netns.
              LocalHostAuth = false;
              # qbittorrent's HostHeaderValidation rejects any Host that isn't
              # its bind address; CSRFProtection rejects when Origin/Referer
              # don't match Host. Both misfire behind caddy, which preserves
              # the client hostname (qb.<BASE_DOMAIN>) rather than the
              # namespace IP. Disable both: TLS termination + SNI matching at
              # caddy already gate the requests, and AuthSubnetWhitelist
              # below scopes who can talk to the WebUI without a login.
              HostHeaderValidation = false;
              CSRFProtection = false;
              # Skip the WebUI login for trusted private ranges -- mirrors the
              # LocalHostAuth UX and matches the LAN whitelist used elsewhere.
              # 192.168.15.0/24 (the wg netns bridge) falls inside 192.168.0.0/16,
              # so caddy → namespace traffic is covered.
              AuthSubnetWhitelistEnabled = true;
              AuthSubnetWhitelist = lib.concatStringsSep "," (
                self.lib.lan.ipv4
                ++ self.lib.lan.ipv6
                ++ [
                  "127.0.0.0/8"
                  "::1"
                ]
              );
            };
          };
        };
      };

      # Seed the downloads directory with the same setgid/group layout as
      # the rest of /mnt/media so handoffs to the *arrs work out of the box.
      systemd.tmpfiles.rules = [
        "d ${defaultSavePath} 02775 qbittorrent media - -"
      ];

      services.reverse-proxy.routes.qbittorrent.aliases = [
        "qb"
        "torrent"
      ];

      systemd.services.qbittorrent.vpnConfinement = {
        enable = true;
        vpnNamespace = "wg";
      };

      vpnNamespaces.wg.portMappings = [
        {
          from = webuiPort;
          to = webuiPort;
          protocol = "tcp";
        }
      ];
      # No static openVPNPorts: qbittorrent-natpmp leases a port from the
      # VPN at runtime and opens it in the namespace's INPUT chain.

      systemd.services.qbittorrent-natpmp = {
        description = "NAT-PMP port forwarder for qBittorrent";
        wantedBy = [ "multi-user.target" ];
        after = [
          "wg-tunnel.service"
          "qbittorrent.service"
        ];
        wants = [ "qbittorrent.service" ];

        vpnConfinement = {
          enable = true;
          vpnNamespace = "wg";
        };

        path = with pkgs; [
          libnatpmp
          curl
          iptables
          iproute2
          gawk
          gnugrep
          coreutils
        ];

        serviceConfig = {
          Type = "simple";
          Restart = "always";
          RestartSec = "10s";
          AmbientCapabilities = [ "CAP_NET_ADMIN" ];
          CapabilityBoundingSet = [ "CAP_NET_ADMIN" ];
        };

        script = ''
          set -uo pipefail
          webui=http://127.0.0.1:${toString webuiPort}
          fw_port=0

          trap 'iptables -F natpmp-in 2>/dev/null || true' EXIT

          # Derive the NAT-PMP gateway from wg0's assigned address: most
          # WireGuard VPN providers (ProtonVPN, Mullvad, AzireVPN, ...) put
          # the NAT-PMP server at the .1 of the client's /24. If a provider
          # ever deviates from that, natpmpc errors will surface it here.
          addr=$(ip -4 -o addr show dev wg0 2>/dev/null | awk '{print $4}' | cut -d/ -f1)
          if [ -z "$addr" ]; then
            echo "wg0 has no IPv4 address; is wg.service up?" >&2
            exit 1
          fi
          gateway="$(echo "$addr" | cut -d. -f1-3).1"
          echo "deriving NAT-PMP gateway $gateway from wg0 address $addr"

          # Force the wg tunnel subnet via wg0 with a /24 override route.
          # The namespace's `allowedIngress` rules can install broader routes
          # (e.g. 10.0.0.0/8 via the host bridge) that capture the VPN
          # gateway address, so NAT-PMP requests never reach the tunnel.
          subnet="$(echo "$addr" | cut -d. -f1-3).0/24"
          # proto static so wg-up's sync_bridge_routes (which only prunes
          # proto boot) keeps this route across wg.service reloads.
          if ip route replace "$subnet" dev wg0 proto static; then
            echo "pinned $subnet via wg0 (override for allowedIngress routes)"
          else
            echo "warn: failed to pin $subnet via wg0" >&2
          fi

          lease() {
            local proto=$1 out rc
            # Capture stdout; let stderr flow to the journal for diagnosis.
            out=$(natpmpc -a 1 0 "$proto" 60 -g "$gateway")
            rc=$?
            if [ $rc -ne 0 ]; then
              echo "natpmpc $proto failed (exit $rc)" >&2
              return 1
            fi
            printf '%s\n' "$out" | grep -m1 -oP 'Mapped public port \K[0-9]+'
          }

          set_fw_port() {
            local port=$1
            iptables -N natpmp-in 2>/dev/null || true
            iptables -C INPUT -i wg0 -j natpmp-in 2>/dev/null || iptables -I INPUT -i wg0 -j natpmp-in
            iptables -F natpmp-in
            iptables -A natpmp-in -p tcp --dport "$port" -j ACCEPT
            iptables -A natpmp-in -p udp --dport "$port" -j ACCEPT
          }

          current_qb_port() {
            curl -sf --max-time 2 "$webui/api/v2/app/preferences" \
              | grep -m1 -oP '"listen_port":\K[0-9]+'
          }

          sync_qb_port() {
            local target=$1 current _
            for _ in 1 2 3 4 5 6 7 8 9 10; do
              if current=$(current_qb_port) && [ -n "$current" ]; then
                if [ "$current" = "$target" ]; then
                  return 0
                fi
                if curl -sf --max-time 2 \
                     --data-urlencode "json={\"listen_port\":$target}" \
                     "$webui/api/v2/app/setPreferences" >/dev/null
                then
                  echo "qbittorrent listen_port updated to $target (was $current)"
                  return 0
                fi
              fi
              sleep 2
            done
            echo "warn: failed to sync port $target to qbittorrent (will retry)" >&2
            return 1
          }

          while :; do
            if ! tcp_port=$(lease tcp) || [ -z "$tcp_port" ]; then
              echo "tcp lease failed; retrying in 10s" >&2
              sleep 10
              continue
            fi

            if ! udp_port=$(lease udp) || [ -z "$udp_port" ]; then
              echo "udp lease failed (tcp='$tcp_port'); retrying in 10s" >&2
              sleep 10
              continue
            fi

            port=$tcp_port
            if [ "$tcp_port" != "$udp_port" ]; then
              echo "warn: tcp ($tcp_port) and udp ($udp_port) ports differ; using $port" >&2
            fi

            if [ "$port" != "$fw_port" ] || ! iptables -C INPUT -i wg0 -j natpmp-in 2>/dev/null; then
              if [ "$port" != "$fw_port" ]; then
                echo "VPN assigned port $port (was $fw_port)"
              else
                echo "restoring natpmp-in firewall rules for port $port"
              fi
              set_fw_port "$port"
              fw_port=$port
            fi

            if sync_qb_port "$port"; then
              sleep 45
            else
              sleep 15
            fi
          done
        '';
      };

    };
}
