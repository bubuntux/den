{ self, ... }:
{
  flake.modules.nixos.cachix-push =
    { config, pkgs, ... }:
    let
      watchScript = pkgs.writeShellScript "cachix-watch-den" ''
        set -eu
        TOKEN_FILE=${config.sops.secrets.cachix_auth_token.path}
        if [ ! -r "$TOKEN_FILE" ]; then
          echo "cachix-push: token not readable, exiting" >&2
          exit 1
        fi
        export CACHIX_AUTH_TOKEN="$(cat "$TOKEN_FILE")"
        exec ${pkgs.cachix}/bin/cachix watch-store den
      '';
    in
    {
      key = "den:nixos.cachix-push";
      imports = [ self.modules.nixos.sops ];

      sops.secrets.cachix_auth_token = {
        sopsFile = "${self}/secrets/zuko.yaml";
        restartUnits = [ "cachix-watch-store.service" ];
      };

      systemd.services.cachix-watch-store = {
        description = "Push newly built Nix store paths to Cachix (den)";
        after = [
          "network-online.target"
          "nix-daemon.socket"
        ];
        wants = [ "network-online.target" ];
        wantedBy = [ "multi-user.target" ];
        serviceConfig = {
          ExecStart = watchScript;
          Restart = "on-failure";
          RestartSec = "10s";
        };
      };
    };
}
