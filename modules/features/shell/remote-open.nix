_:
let
  port = 19988;
in
{
  flake.lib.remoteOpenPort = port;

  flake.modules = {
    homeManager.remote-open-server =
      {
        lib,
        pkgs,
        ...
      }:
      let
        handler = pkgs.writeShellApplication {
          name = "remote-open-handler";
          text = ''
            url=""
            IFS= read -r -t 2 -n 4096 url || [ -n "$url" ] || exit 0
            url="''${url%$'\r'}"

            case "$url" in
              http://* | https://*) ;;
              *)
                printf 'ERR\n'
                exit 1
                ;;
            esac

            if [[ "$url" =~ [[:space:][:cntrl:]] ]]; then
              printf 'ERR\n'
              exit 1
            fi

            # Login shell picks up WAYLAND_DISPLAY and session env set in /etc/profile.
            /bin/sh -l -c 'exec xdg-open "$1" </dev/null >/dev/null 2>&1 &' remote-open "$url"
            printf 'OK\n'
          '';
        };
      in
      {
        key = "den:homeManager.remote-open-server";

        systemd.user = {
          sockets.remote-open = {
            Unit.Description = "Remote URL opener socket";
            Socket = {
              ListenStream = "127.0.0.1:${toString port}";
              Accept = true;
            };
            Install.WantedBy = [ "sockets.target" ];
          };

          services."remote-open@" = {
            Unit.Description = "Remote URL opener handler";
            Service = {
              ExecStart = lib.getExe handler;
              StandardInput = "socket";
              StandardOutput = "socket";
              StandardError = "journal";
              # Don't kill a freshly cold-started browser when the handler exits.
              KillMode = "process";
            };
          };
        };
      };

    homeManager.remote-open-client =
      { pkgs, ... }:
      let
        xdg-open = pkgs.writeShellApplication {
          name = "xdg-open";
          runtimeInputs = [ pkgs.netcat-openbsd ];
          text = ''
            if [ "$#" -lt 1 ]; then
              echo "usage: xdg-open <url>" >&2
              exit 1
            fi

            url="$1"

            if reply=$(printf '%s\n' "$url" | nc -w 2 -N 127.0.0.1 ${toString port} 2>/dev/null) && [ "$reply" = "OK" ]; then
              exit 0
            fi

            if [ -w /dev/tty ]; then
              printf '\nOpen URL: %s\n' "$url" >/dev/tty
            else
              printf 'Open URL: %s\n' "$url" >&2
            fi
          '';
        };
      in
      {
        key = "den:homeManager.remote-open-client";

        home.packages = [ xdg-open ];
        home.sessionVariables.BROWSER = "xdg-open";
      };
  };
}
