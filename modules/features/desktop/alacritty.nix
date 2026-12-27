{ self, ... }:
{
  # One of the terminals behind den.desktop.terminal. See AGENTS.md,
  # "Choosing a terminal".
  flake.modules.homeManager.alacritty = {
    key = "den:homeManager.alacritty";
    imports = [ self.modules.homeManager.session-options ];

    den.session.terminal = "alacritty";
    den.session.terminalDesktop = "Alacritty.desktop";

    # Upstream's Alacritty.desktop omits X-TerminalArg* keys that
    # xdg-terminal-exec reads for --dir=%f from Thunar.
    xdg.desktopEntries.Alacritty = {
      name = "Alacritty";
      genericName = "Terminal";
      comment = "A fast, cross-platform, OpenGL terminal emulator";
      exec = "alacritty";
      icon = "Alacritty";
      categories = [
        "System"
        "TerminalEmulator"
      ];
      startupNotify = true;
      terminal = false;
      settings = {
        TryExec = "alacritty";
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
        env.TERM = "xterm-256color";
        mouse.hide_when_typing = true;
        scrolling.history = 10000;
      };
    };
  };
}
