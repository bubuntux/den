{
  flake.modules.nixos.plex =
    { lib, pkgs, ... }:
    # Upstream services.plex module has no port option; 32400 is the Plex
    # Media Server's hard-coded web port.
    let
      port = 32400;
    in
    {
      key = "den:nixos.plex";
      services.plex = {
        enable = true;
        package = pkgs.unstable.plex;
        openFirewall = true;
        accelerationDevices = [ "/dev/dri/renderD128" ];
      };

      # `render` owns /dev/dri/renderD128 (GPU compute / VA-API), `video` owns
      # the legacy card0 node. Required for Plex Pass hardware transcoding to
      # find the iGPU; without these groups the transcoder probe fails
      # silently and Plex falls back to software encoding.
      users.users.plex.extraGroups = [
        "media"
        "render"
        "video"
      ];

      # Plex's dataDir is a bind-mount of /mnt/config/plex/... (see
      # appa.nix); /mnt/media holds the library. The bind chain via
      # var-lib-plex.mount already orders against /mnt/config implicitly,
      # but list both explicitly so the dependency survives any refactor
      # of the bind setup.
      systemd.services.plex.unitConfig.RequiresMountsFor = [
        "/mnt/config"
        "/mnt/media"
      ];

      # Resource caps (percent-of-RAM scales with hardware upgrades).
      # Plex took a SIGKILL (likely OOM) on 2026-05-22 — the in-cgroup cap
      # makes any future OOM kill plex itself instead of the kernel hunting
      # for the largest process system-wide. CPUWeight=150 keeps streams
      # smooth under contention.
      systemd.services.plex.serviceConfig = {
        # Upstream nixpkgs sets SIGQUIT (core-dumps Plex); SIGTERM lets
        # PlexMediaServer exit cleanly and KillMode=mixed immediately SIGKILLs
        # orphaned Plex Script Host children instead of hanging 90s.
        KillSignal = lib.mkForce "SIGTERM";
        KillMode = "mixed";
        MemoryHigh = "15%";
        MemoryMax = "25%";
        MemorySwapMax = "10%";
        CPUWeight = 150;
        IOWeight = 150;
      };

      # Allowlist for Plex's own infrastructure (Plex Relay, metadata) so
      # legitimate Plex traffic doesn't get flagged. No acquisition needed
      # — this collection only ships a parser that whitelists known IPs.
      services.crowdsec.hub.collections = [ "crowdsecurity/plex" ];

      services.reverse-proxy.routes.plex = {
        inherit port;
        aliases = [ "px" ];
        public = true;
        # Disable response buffering so streaming starts responding to the
        # client immediately (matters for video seek / first-frame latency).
        proxyConfig = ''
          flush_interval -1
        '';
      };

      virtualisation.vmVariant.virtualisation.forwardPorts = [
        {
          from = "host";
          host.port = port;
          guest.port = port;
        }
      ];
    };
}
