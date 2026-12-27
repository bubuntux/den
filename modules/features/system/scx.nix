{ ... }:
{
  flake.modules.nixos.scx = {
    key = "den:nixos.scx";
    services.scx-loader = {
      enable = true;
      config = {
        default_sched = "scx_lavd";
        default_mode = "Auto";
        # Follow power-profiles-daemon (power-saver/balanced/performance)
        # instead of scx_lavd's default load-based --autopilot.
        scheds.scx_lavd.auto_mode = [ "--autopower" ];
      };
    };
  };
}
