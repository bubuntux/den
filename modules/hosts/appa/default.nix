{
  inputs,
  self,
  ...
}:
{
  flake-file.inputs.nixos-hardware.url = "github:nixos/nixos-hardware";

  flake.nixosConfigurations.appa = inputs.nixpkgs.lib.nixosSystem {
    specialArgs = { inherit self inputs; };
    system = "x86_64-linux";
    modules = [ self.modules.nixos.appa ];
  };

  flake.deploy.nodes.appa = {
    hostname = "appa";
    sshUser = "bbtux";
    # sudo-rs prompts, and root SSH is off; deploy-rs pipes the password into
    # `sudo -u root -S -p ""`.
    interactiveSudo = true;
    # Push the closure over LAN instead of making a J5040 pull it from
    # cache.nixos.org.
    fastConnection = true;
    # A contended appa drops sshd, and the default 30 s confirm window reads
    # that as a failed deploy and rolls back a good one.
    confirmTimeout = 120;
    activationTimeout = 600;
    profiles.system = {
      user = "root";
      path = inputs.deploy-rs.lib.x86_64-linux.activate.nixos self.nixosConfigurations.appa;
    };
  };

  # Host identity and operating policy. Hardware, storage, networking and the
  # Plex migration are separate fragments of this same module name -- each gets
  # its own `key`, and flake.modules merges them into one imports list.
  #
  # Everything here argues from one premise: a headless box that can sit
  # unreachable for weeks, on 4 slow cores and limited RAM.
  flake.modules.nixos.appa =
    { lib, pkgs, ... }:
    {
      key = "den:nixos.appa#host";
      imports = with self.modules.nixos; [
        profile-nas
        inputs.nixos-hardware.nixosModules.common-cpu-intel
        inputs.nixos-hardware.nixosModules.common-pc-ssd
      ];

      networking.hostName = "appa";
      system.stateVersion = "25.11";

      # Daily live switch in the quiet 04:15-05:15 gap (after Bazarr's 04:00
      # subtitle scan, before gickup at 05:15). Reboots are handled separately
      # on Sunday once a week rather than via allowReboot.
      system.autoUpgrade = {
        # Unattended and switching live, so follow the branch CI advances only
        # on a full pass rather than whatever is on main right now.
        flake = "github:bubuntux/den/green#appa";
        dates = "*-*-* 04:15:00";
        randomizedDelaySec = "5min";
        operation = "switch";
        allowReboot = false;
      };

      systemd.services.weekly-reboot = {
        description = "Weekly reboot to pick up staged kernel and microcode";
        after = [ "nixos-upgrade.service" ];
        serviceConfig.Type = "oneshot";
        script = ''
          state="$(${pkgs.systemd}/bin/systemctl is-active nixos-upgrade.service || true)"
          if [ "$state" = "active" ] || [ "$state" = "activating" ]; then
            echo "Skipping weekly reboot: nixos-upgrade.service is $state"
            exit 0
          fi
          exec ${pkgs.systemd}/bin/systemctl reboot
        '';
      };

      systemd.timers.weekly-reboot = {
        description = "Weekly reboot timer";
        wantedBy = [ "timers.target" ];
        timerConfig = {
          OnCalendar = "Sun *-*-* 04:45:00";
          Persistent = false;
        };
      };

      # 4-core J5040 with limited RAM; keep build parallelism conservative
      # so Go-heavy builds (caddy + plugins) don't trigger OOM/kernel oops.
      nix.settings = {
        max-jobs = 1;
        cores = 2;
      };

      # Half a core reserved for the kernel, journald and sshd. Without it, an
      # Immich backfill plus a qbittorrent recheck plus an *arr scan pin all
      # four cores and the box looks frozen without anything having OOM'd
      # (2026-05-24). 350% = 4 cores minus that headroom.
      systemd.slices.system.sliceConfig.CPUQuota = "350%";

      # A wedged kernel otherwise sits pingable-but-dead until someone walks
      # over: panic on oops or lockup, reboot 10 s later, and let wdat_wdt
      # reset the board if PID 1 stops petting it. efi_pstore keeps the panic.
      boot.kernel.sysctl = {
        "kernel.panic" = 10;
        "kernel.panic_on_oops" = 1;
        "kernel.hardlockup_panic" = 1;
        "kernel.softlockup_panic" = 1;
        # zramSwap (storage.nix): prefer compressed RAM over dropping page cache,
        # and skip multi-page swap readahead (zram is random-access).
        "vm.swappiness" = 100;
        "vm.page-cluster" = 0;
        # Caddy HTTP/3 (quic-go) asks for ~7.5 MB UDP buffers.
        "net.core.rmem_max" = 7500000;
        "net.core.wmem_max" = 7500000;
        "net.ipv4.tcp_rmem" = "4096 131072 7500000";
        "net.ipv4.tcp_wmem" = "4096 16384 7500000";
        "net.ipv4.tcp_mtu_probing" = 1;
        # Override bundle-host's BBRv1: loss-blind pacing overruns shallow
        # 100 Mbps TV NIC / Wi-Fi buffers on LAN.
        "net.core.default_qdisc" = "fq_codel";
        "net.ipv4.tcp_congestion_control" = "cubic";
      };
      systemd.settings.Manager.RuntimeWatchdogSec = "60s";

      # geoclue cannot set the timezone on a headless host: timedated's dbus
      # policy only grants it to interactive callers.
      time.timeZone = "America/Chicago";
      services.automatic-timezoned.enable = lib.mkForce false;
      services.geoclue2.enable = lib.mkForce false;

      services.postgresql.settings = {
        shared_buffers = "1536MB";
        effective_cache_size = "6GB";
        work_mem = "16MB";
        maintenance_work_mem = "256MB";
        wal_buffers = "16MB";
        checkpoint_completion_target = 0.9;
        random_page_cost = 1.1;
        effective_io_concurrency = 200;
        max_worker_processes = 4;
        max_parallel_workers = 2;
        max_parallel_workers_per_gather = 1;
      };
    };
}
