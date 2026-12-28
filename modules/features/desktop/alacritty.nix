{ self, ... }:
{
  # One of the terminals behind den.desktop.terminal. See AGENTS.md,
  # "Choosing a terminal".
  flake.modules.homeManager.alacritty =
    { lib, pkgs, ... }:
    let
      alacrittyBin = lib.getExe pkgs.alacritty;
      socketRelPath = "alacritty/daemon.sock";
      alacrittyClient = pkgs.writeShellScriptBin "alacritty-client" ''
        sock="''${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/${socketRelPath}"
        [ -S "$sock" ] && ${alacrittyBin} msg --socket "$sock" create-window "$@" 2>/dev/null && exit 0
        exec ${alacrittyBin} "$@"
      '';
    in
    {
      key = "den:homeManager.alacritty";
      imports = [ self.modules.homeManager.session-options ];

      den.session.terminal = "alacritty-client";
      den.session.terminalDesktop = "Alacritty.desktop";

      home.packages = [ alacrittyClient ];

      # Daemon bound to den-session.target (same as foot.service) so GNOME
      # sessions on shared hosts never start it; alacritty-client falls back
      # to spawning a standalone window when the daemon is not running.
      systemd.user.services.alacritty = {
        Unit = {
          Description = "Alacritty terminal daemon";
          PartOf = [ "den-session.target" ];
          After = [ "den-session.target" ];
          ConditionEnvironment = "WAYLAND_DISPLAY";
        };
        Service = {
          RuntimeDirectory = "alacritty";
          ExecStart = "${alacrittyBin} --daemon --socket %t/${socketRelPath}";
          Restart = "on-failure";
        };
        Install.WantedBy = [ "den-session.target" ];
      };

      # Upstream's Alacritty.desktop omits X-TerminalArg* keys that
      # xdg-terminal-exec reads for --dir=%f from Thunar.
      xdg.desktopEntries.Alacritty = {
        name = "Alacritty";
        genericName = "Terminal";
        comment = "A fast, cross-platform, OpenGL terminal emulator";
        exec = "alacritty-client";
        icon = "Alacritty";
        categories = [
          "System"
          "TerminalEmulator"
        ];
        startupNotify = true;
        terminal = false;
        settings = {
          TryExec = "alacritty-client";
          StartupWMClass = "Alacritty";
          X-TerminalArgExec = "-e";
          X-TerminalArgDir = "--working-directory";
          X-TerminalArgTitle = "--title";
          X-TerminalArgAppId = "--class";
          X-TerminalArgHold = "--hold";
        };
      };

      programs.alacritty = {
        enable = true;

        settings = {
          mouse.hide_when_typing = true;
        };
      };
    };
}
