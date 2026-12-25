{ self, ... }:
{
  # The other terminal behind den.desktop.terminal, and the default. GPU
  # rendering is not why -- see AGENTS.md, "Choosing a terminal".
  flake.modules.homeManager.ghostty = {
    key = "den:homeManager.ghostty";
    imports = [ self.modules.homeManager.session-options ];

    den.session.terminal = "ghostty";
    den.session.terminalDesktop = "com.mitchellh.ghostty.desktop";

    # Upstream's desktop entry passes --gtk-single-instance=true, which forwards
    # to the running process and drops --working-directory from xdg-terminal-exec.
    # Leaving it to Ghostty's default (detect) keeps single-instance for plain
    # launches while spawning a fresh instance whenever CLI args are passed.
    xdg.desktopEntries."com.mitchellh.ghostty" = {
      name = "Ghostty";
      comment = "A terminal emulator";
      exec = "ghostty";
      icon = "com.mitchellh.ghostty";
      categories = [
        "System"
        "TerminalEmulator"
      ];
      startupNotify = true;
      terminal = false;
      settings = {
        TryExec = "ghostty";
        Keywords = "terminal;tty;pty;";
        StartupWMClass = "com.mitchellh.ghostty";
        X-GNOME-UsesNotifications = "true";
        X-TerminalArgExec = "-e";
        X-TerminalArgTitle = "--title=";
        X-TerminalArgAppId = "--class=";
        X-TerminalArgDir = "--working-directory=";
        X-TerminalArgHold = "--wait-after-command";
      };
    };

    programs.ghostty = {
      enable = true;

      settings = {
        # Upstream's default list with the two ssh features flipped on; setting
        # the key replaces it wholesale, so the rest is repeated verbatim.
        shell-integration-features = "cursor,no-sudo,title,ssh-env,ssh-terminfo,path";

        theme = "One Dark Two";

        confirm-close-surface = false;
        resize-overlay = "never";
        app-notifications = "no-clipboard-copy";
        copy-on-select = false;

        # Only the window: tabs and splits have keys of their own, and keep
        # inheriting. See AGENTS.md, "Choosing a terminal".
        window-inherit-working-directory = false;

        font-family = "Hack Nerd Font Mono";
        font-size = 12;
        background-opacity = 0.9;
        mouse-hide-while-typing = true;

        # Not "none": this file is home-wide and GNOME would lose its titlebar
        # with it. See AGENTS.md, "Choosing a terminal".
        window-decoration = "server";

        # Upstream binds toggle_fullscreen here, swallowing Ctrl+Enter before TUIs see it.
        keybind = [
          "ctrl+enter=unbind"
        ];
      };
    };
  };
}
