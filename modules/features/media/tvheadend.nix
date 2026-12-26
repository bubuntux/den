{ self, ... }:
{
  flake.modules.nixos.tvheadend =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    # Dropped from nixpkgs in PR #336395 for want of a maintainer, so this runs
    # the linuxserver image -- the only container on appa. HTTP on 9981;
    # HTSP on 9982 (loopback-only, for the local Jellyfin TVHeadend plugin).
    let
      port = 9981;
      htspPort = 9982;
      # Clear of nixpkgs' 1-399 static table and the 999-downward dynamic range.
      uid = 500;
      gid = 500;

      # Pipe-mux wrappers, picked per mux in the tvheadend UI:
      #
      #   pipe:///etc/tvheadend/streamlink-es  ...   -> via the tvh-es exit (Spain)
      #   pipe:///etc/tvheadend/streamlink-mx  ...   -> via the tvh-mx exit (Mexico)
      #   pipe:///etc/tvheadend/streamlink     ...   -> direct
      #
      # Installed on the host and bind-mounted rather than pip-installed in the
      # container, which would need network at start and pin nothing. Bound as
      # individual files because environment.etc leaves a dangling /etc/static
      # symlink inside the container.
      # Cap ffmpeg's per-input probe on DASH named pipes (defaults to 5s/5MB)
      # so cold tunes beat ExoPlayer's 15s live.m3u8 timeout. Omit +nobuffer:
      # it discards probed packets, dropping the first segment's IDR keyframe
      # and delaying video by one GOP (~2s) right onto Jellyfin's 2s probe cap.
      streamlinkFfmpeg = pkgs.writeShellScript "streamlink-ffmpeg" ''
        args=()
        for arg in "$@"; do
          if [[ "$arg" == "-i" ]]; then
            args+=(-analyzeduration 500000 -probesize 500000)
          elif [[ "$arg" == "-f" ]]; then
            args+=(-mpegts_flags +resend_headers)
          fi
          args+=("$arg")
        done
        exec ${pkgs.ffmpeg}/bin/ffmpeg "''${args[@]}"
      '';
      # TVheadend pipe:// muxes read MPEG-TS on stdout; streamlink's ffmpegmux
      # defaults to matroska for DASH streams, which tvheadend drops as no input.
      streamlinkArgs = "--stdout --ffmpeg-fout mpegts --ffmpeg-ffmpeg ${streamlinkFfmpeg} --ffmpeg-no-validation --dash-manifest-reload-attempts 5 --stream-segmented-queue-deadline 10 --retry-open 3 --default-stream 720p,480p,best";
      streamlinkDirect = pkgs.writeShellScriptBin "streamlink" ''
        exec ${pkgs.streamlink}/bin/streamlink \
          ${streamlinkArgs} \
          "$@"
      '';
      streamlinkVpnServer = pkgs.writeShellScript "streamlink-vpn-server" ''
        set -euo pipefail
        mapfile -d "" -t args
        (( ''${#args[@]} > 0 ))
        exec ${pkgs.streamlink}/bin/streamlink \
          ${streamlinkArgs} \
          "''${args[@]}"
      '';
      mkStreamlinkVpn =
        region:
        let
          unitName = "streamlink-${region}";
          vpnNamespace = "tvh-${region}";
          socketDir = "/run/${unitName}";
          socketPath = "${socketDir}/streamlink.sock";
          wrapper = pkgs.writeShellScriptBin unitName ''
            exec ${pkgs.python3}/bin/python3 ${./_streamlink-vpn-client.py} ${socketPath} "$@"
          '';
        in
        {
          inherit
            unitName
            socketDir
            wrapper
            ;
          socket = {
            description = "Unix socket for streamlink inside ${vpnNamespace}";
            wantedBy = [ "sockets.target" ];
            socketConfig = {
              ListenStream = socketPath;
              Accept = true;
              SocketUser = "tvheadend";
              SocketGroup = "tvheadend";
              SocketMode = "0660";
              DirectoryMode = "0755";
              MaxConnections = 16;
            };
          };
          service = {
            description = "Streamlink egress inside ${vpnNamespace}";

            vpnConfinement = {
              enable = true;
              inherit vpnNamespace;
            };

            # DynamicUser sets no HOME (and enables PrivateTmp); streamlink calls
            # Path.home() at import time unless XDG_CACHE_HOME / HOME are set.
            environment = {
              HOME = "/tmp";
              XDG_CACHE_HOME = "/tmp/.cache";
              XDG_CONFIG_HOME = "/tmp/.config";
            };

            serviceConfig = {
              ExecStart = streamlinkVpnServer;
              StandardInput = "socket";
              StandardOutput = "socket";
              StandardError = "journal";
              DynamicUser = true;
              # streamlink exits 1 on EPIPE when tvheadend stops a mux.
              SuccessExitStatus = [
                1
                "SIGPIPE"
              ];
              MemoryHigh = "256M";
              MemoryMax = "512M";
              CPUWeight = 150;
              IOWeight = 150;
            };
          };
        };
      streamlinkEs = mkStreamlinkVpn "es";
      streamlinkMx = mkStreamlinkVpn "mx";
      # Live CDN CNAME points at Fastly's IPv4-only map, where shared VPN IPv4
      # exits trip 492s; resolve it dynamically to Fastly's dualstack IPv6 map
      # so each tunnel uses its own IPv6 address without hardcoding IPs.
      streamlinkEsSiteCustomize = pkgs.writeTextDir "sitecustomize.py" ''
        import socket

        _orig_getaddrinfo = socket.getaddrinfo


        def _getaddrinfo(host, port, family=0, type=0, proto=0, flags=0):
            if host == "atres-live.atresmedia.com":
                try:
                    return _orig_getaddrinfo(
                        "dualstack.atresmedia.map.fastly.net",
                        port,
                        socket.AF_INET6,
                        type,
                        proto,
                        flags,
                    )
                except socket.gaierror:
                    pass
            return _orig_getaddrinfo(host, port, family, type, proto, flags)


        socket.getaddrinfo = _getaddrinfo
      '';

      # XMLTV grabber for the Spanish FTA channels; appears in Channel/EPG ->
      # EPG Grabber Modules after a rebuild. The image's own tv_grab_url takes
      # the URL positionally and tvheadend calls grabbers with no arguments, so
      # it silently produces nothing; this bakes the URL in and answers the
      # --description/--version/--capabilities probes.
      #
      # epgshare01 rather than open-epg, whose Spain bundles ship no <category>
      # elements at all, so nothing can classify programmes. Its channel ids are
      # dotted (Antena.3.es), so remap streamlink channels once after a switch.
      #
      # The guards are not paranoia: on 2026-05-26 an upstream served an HTML
      # error page with a 200 for a .gz path, and the bad payloads saturated
      # tvheadend's single spawn slot until the web UI stopped responding.
      # EPG is not geo-restricted, so this does not go through the VPN namespaces.
      mkEpgGrabber =
        {
          name,
          description,
          url,
        }:
        pkgs.writeShellScriptBin name ''
          set -euo pipefail

          case "''${1:-}" in
            --description)  echo "${description}"; exit 0 ;;
            --version)      echo "1.0"; exit 0 ;;
            --capabilities) echo "baseline"; exit 0 ;;
          esac

          url=${url}

          tmp=$(${pkgs.coreutils}/bin/mktemp)
          trap '${pkgs.coreutils}/bin/rm -f "$tmp"' EXIT

          # epgshare01 MX1 starts with a UTF-8 BOM.
          if ! ${pkgs.curl}/bin/curl -fsSL --max-time 30 "$url" \
               | ${pkgs.gzip}/bin/gunzip \
               | ${pkgs.gnused}/bin/sed '1s/^\xef\xbb\xbf//' > "$tmp"; then
            echo "${name}: fetch or gunzip of $url failed" >&2
            exit 1
          fi

          header=$(${pkgs.coreutils}/bin/head -c 512 "$tmp")

          if [[ "$header" != '<?xml'* ]]; then
            echo "${name}: response is not XML (upstream change?)" >&2
            exit 1
          fi

          if [[ "$header" != *'<tv '* ]]; then
            echo "${name}: XML doesn't look like XMLTV (no <tv> root)" >&2
            exit 1
          fi

          ${pkgs.coreutils}/bin/cat "$tmp"
        '';
      tvGrabAtresplayer = mkEpgGrabber {
        name = "tv_grab_es_atresplayer";
        description = "Spain (Atresmedia community XMLTV)";
        url = "https://epgshare01.online/epgshare01/epg_ripper_ES1.xml.gz";
      };
      tvGrabMx = mkEpgGrabber {
        name = "tv_grab_mx_epgshare01";
        description = "Mexico (epgshare01 community XMLTV)";
        url = "https://epgshare01.online/epgshare01/epg_ripper_MX1.xml.gz";
      };
    in
    {
      key = "den:nixos.tvheadend";
      imports = with self.modules.nixos; [
        media-registry
        vpn-confinement-tvh
      ];

      den.media.services.tvheadend = {
        inherit port;
        # The service is the podman unit, not a native `tvheadend.service`.
        unit = "podman-tvheadend";
        # Or a missed mount writes into the root fs and shadows the bind later.
        requiresMounts = [
          "/mnt/config"
          "/mnt/media"
        ];
        # Like jellyfin/plex: streaming wins CPU contention over scanners.
        # Observed sub-200MB, capped above that against a runaway grabber.
        resources = {
          memoryHigh = "5%";
          memoryMax = "10%";
          cpuWeight = 150;
          ioWeight = 150;
        };
      };

      users.users.tvheadend = {
        isSystemUser = true;
        group = "tvheadend";
        # video: read /dev/dvb adapter nodes (host udev rule sets GROUP=video).
        # (`media`, for writing into /mnt/media/recordings alongside the *arr
        # stack, comes from the registry.)
        extraGroups = [ "video" ];
        inherit uid;
      };
      users.groups.tvheadend.gid = gid;

      # The image builds its `abc` user from PUID but imports no supplementary
      # groups, so writing to /mnt/media/recordings needs --group-add by GID.
      virtualisation.oci-containers.containers.tvheadend = {
        image = "lscr.io/linuxserver/tvheadend:latest";
        labels."io.containers.autoupdate" = "registry";
        environment = {
          PUID = toString uid;
          PGID = toString gid;
          UMASK = "002";
          TZ = config.time.timeZone;
        };
        volumes = [
          "/mnt/config/tvheadend:/config"
          "/mnt/media/recordings:/recordings"
          # The streamlink closure; the wrappers are bound as files below.
          "/nix/store:/nix/store:ro"
          "${streamlinkDirect}/bin/streamlink:/etc/tvheadend/streamlink:ro"
          "${streamlinkEs.wrapper}/bin/${streamlinkEs.unitName}:/etc/tvheadend/streamlink-es:ro"
          "${streamlinkMx.wrapper}/bin/${streamlinkMx.unitName}:/etc/tvheadend/streamlink-mx:ro"
          # Bind parent directories rather than socket files so restarting a
          # socket unit doesn't leave a stale inode inside the container.
          "${streamlinkEs.socketDir}:${streamlinkEs.socketDir}"
          "${streamlinkMx.socketDir}:${streamlinkMx.socketDir}"
          # /usr/local/bin/ is on the LSIO image's PATH so tvheadend's
          # grabber discovery picks this up alongside the bundled tv_grab_*
          # scripts in /usr/bin/.
          "${tvGrabAtresplayer}/bin/tv_grab_es_atresplayer:/usr/local/bin/tv_grab_es_atresplayer:ro"
          "${tvGrabMx}/bin/tv_grab_mx_epgshare01:/usr/local/bin/tv_grab_mx_epgshare01:ro"
        ];
        # Loopback only: LAN web access flows through caddy; HTSP is for local Jellyfin.
        ports = [
          "127.0.0.1:${toString port}:${toString port}"
          "127.0.0.1:${toString htspPort}:${toString htspPort}"
        ];
        devices = [ "/dev/dvb:/dev/dvb" ];
        extraOptions = [
          "--group-add=${toString config.users.groups.video.gid}"
          "--group-add=${toString config.users.groups.media.gid}"
        ];
      };

      systemd.services = {
        podman-tvheadend = {
          after = [
            "${streamlinkEs.unitName}.socket"
            "${streamlinkMx.unitName}.socket"
          ];
          wants = [
            "${streamlinkEs.unitName}.socket"
            "${streamlinkMx.unitName}.socket"
          ];
        };
        "${streamlinkEs.unitName}@" = lib.recursiveUpdate streamlinkEs.service {
          environment.PYTHONPATH = "${streamlinkEsSiteCustomize}";
        };
        "${streamlinkMx.unitName}@" = streamlinkMx.service;
      };

      systemd.sockets = {
        ${streamlinkEs.unitName} = streamlinkEs.socket;
        ${streamlinkMx.unitName} = streamlinkMx.socket;
      };

      systemd.tmpfiles.rules = [
        "d /mnt/config/tvheadend 0750 tvheadend tvheadend - -"
        # Setgid so new recordings inherit the media group -- matches the
        # /mnt/media/* layout the *arr stack relies on for cross-service
        # handoffs (see profile-nas.nix).
        "d /mnt/media/recordings 02775 tvheadend media   - -"
      ];

      services.reverse-proxy.routes.tvheadend = {
        aliases = [ "tv" ];
        # public defaults to false -- LAN-only, matches the *arr admin UIs.
      };
    };
}
