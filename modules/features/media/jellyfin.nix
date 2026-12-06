{ self, ... }:
{
  flake.modules.nixos.jellyfin =
    { pkgs, ... }:
    # Upstream services.jellyfin module has no port option; these are the
    # hard-coded HTTP/HTTPS ports baked into the Jellyfin binary.
    let
      port = 8096;
      httpsPort = 8920;
    in
    {
      key = "den:nixos.jellyfin";
      imports = [ self.modules.nixos.media-registry ];

      services.jellyfin = {
        enable = true;
        openFirewall = true;
        # 10.11 gets no fix for the 2026-09 advisories (GHSA-hw73-62vp-9gxf);
        # 12.x is unstable-only, and its database migration is one-way. The
        # module is compatible across channels, so only the package crosses.
        package = pkgs.unstable.jellyfin;
        forceEncodingConfig = true;
        hardwareAcceleration = {
          enable = true;
          type = "vaapi";
          device = "/dev/dri/renderD128";
        };
        transcoding = {
          enableHardwareEncoding = true;
          # Gemini Lake has low-power VDEnc for H.264 only (not HEVC), so leave HEVC encoding off.
          enableIntelLowPowerEncoding = true;
          enableToneMapping = true;
          throttleTranscoding = true;
          maxConcurrentStreams = 2;
          hardwareDecodingCodecs = {
            h264 = true;
            hevc = true;
            hevc10bit = true;
            mpeg2 = true;
            vc1 = true;
            vp8 = true;
            vp9 = true;
          };
        };
      };

      # `render` owns /dev/dri/renderD128 (GPU compute / VA-API), `video` owns
      # the legacy card0 node. Jellyfin's hwaccel probe checks group membership
      # before opening the device even when the device perms would already
      # permit access, so without these groups the encoder silently falls back
      # to software transcoding -- which on a Pentium Silver pegs the CPU
      # during trickplay / chapter image generation. (`media` comes from the
      # registry.)
      users.users.jellyfin.extraGroups = [
        "render"
        "video"
      ];

      den.media.services.jellyfin = {
        inherit port;
        extraVmPorts = [ httpsPort ];
        umask = "0002";
        # 4K VA-API transcodes pin ~700 MB of unevictable GEM/shmem buffers on
        # top of Jellyfin's own heap; MemoryHigh must sit comfortably above both
        # or the cgroup livelocks in reclaim. CPUWeight=150 beats bulk work.
        resources = {
          memoryHigh = "20%";
          memoryMax = "30%";
          cpuWeight = 150;
          ioWeight = 150;
        };
      };

      # Bound swap (percentage of physical RAM) so an over-limit transcode hits
      # MemoryMax and gets OOM-killed instead of thrashing swap indefinitely.
      systemd.services.jellyfin.serviceConfig.MemorySwapMax = "10%";

      # Catches actual auth failures from Jellyfin's own log stream — slow
      # brute force that stays below caddy-ratelimit wouldn't otherwise
      # trigger anything.
      services.crowdsec.hub.collections = [ "LePresidente/jellyfin" ];
      services.crowdsec.settings.acquisitions = [
        {
          source = "journalctl";
          journalctl_filter = [ "_SYSTEMD_UNIT=jellyfin.service" ];
          labels.type = "syslog";
        }
      ];

      services.reverse-proxy.routes.jellyfin = {
        aliases = [
          "jf"
          "media"
        ];
        public = true;
        # Rate-limit the login endpoint (5/IP/min defaults). Synchronous
        # check, independent of CrowdSec's log-based scenarios.
        rateLimit.paths = [ "/Users/AuthenticateByName" ];
        # Disable response buffering so streaming starts responding to the
        # client immediately (matters for video seek / first-frame latency).
        proxyConfig = ''
          flush_interval -1
        '';
      };

      # Jellyfin 10.10+ refuses to start with <2 GiB free at its data dir.
      # In production the data lives on /mnt/data; in the VM it falls back to /.
      virtualisation.vmVariant.virtualisation.diskSize = 4096;
    };
}
