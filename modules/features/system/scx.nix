{ ... }:
{
  flake.modules.nixos.scx = {
    key = "den:nixos.scx";
    services.scx-loader = {
      enable = true;
      config = {
        default_sched = "scx_lavd";
        default_mode = "Auto";
      };
    };
  };
}
