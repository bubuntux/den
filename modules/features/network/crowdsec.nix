{ self, ... }:
{
  flake.modules.nixos.crowdsec =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    {
      key = "den:nixos.crowdsec";
      imports = [ self.modules.nixos.sops ];

      # Optional; blank is fine, the unit below skips enrollment then. Obtain
      # with `cscli console enroll` on app.crowdsec.net and store it in
      # secrets/appa.yaml as `crowdsec_console_key`.
      sops.secrets.crowdsec_console_key = {
        sopsFile = "${self}/secrets/appa.yaml";
      };

      systemd.services.crowdsec.serviceConfig = {
        # Steady state is ~290 MB; the weights keep bouncer decisions timely
        # while heavy *arr scans run.
        MemoryHigh = "4%";
        MemoryMax = "8%";
        CPUWeight = 125;
        IOWeight = 125;
      };

      # Upstream uses a relative `systemctl` path here.
      systemd.services.crowdsec-update-hub.serviceConfig.ExecStartPost = lib.mkForce [
        "+${pkgs.systemd}/bin/systemctl reload crowdsec.service"
      ];

      services.crowdsec = {
        enable = true;
        autoUpdateService = true;

        settings = {
          config = {
            # Upstream writes settings.contexts here but leaves console_context_path unset.
            crowdsec_service.console_context_path = "/etc/crowdsec/contexts/0-nixos-generated.yaml";

            api.server = {
              # 8080 collides with qbittorrent, 6060 with the Prometheus exporter.
              # reverse-proxy.nix references this port.
              listen_uri = "127.0.0.1:6868";

              online_client = {
                # Pinned to /etc/crowdsec to keep existing CAPI registration intact
                # after 26.11 moved data_dir to /var/lib/crowdsec/data.
                credentials_path = "/etc/crowdsec/online_api_credentials.yaml";
                sharing = true;
                pull = {
                  community = true;
                  blocklists = true;
                };
              };
            };
          };

          parsers = {
            # journalctl acquisitions never set Parsed.program, so hub parsers
            # that filter on it sit at a 0% parse rate.
            s00Raw = [
              {
                onsuccess = "next_stage";
                name = "den/journald-program";
                description = "Set Parsed.program from Labels.type for journalctl sources";
                filter = "evt.Line.Module == 'journalctl'";
                statics = [
                  {
                    meta = "program";
                    expression = "evt.Line.Labels.type";
                  }
                ];
              }
            ];

            # So a misconfigured app cannot get the LAN banned.
            s02Enrich = [
              {
                name = "den/lan-whitelist";
                description = "Trust local networks";
                whitelist = {
                  reason = "trusted LAN ranges";
                  ip = [
                    "127.0.0.1"
                    "::1"
                  ];
                  cidr = self.lib.lan.ipv4 ++ self.lib.lan.ipv6;
                };
              }
            ];
          };

          contexts = [
            {
              context = {
                target_uri = [ "evt.Meta.http_path" ];
                user_agent = [ "evt.Meta.http_user_agent" ];
                method = [ "evt.Meta.http_verb" ];
                status = [ "evt.Meta.http_status" ];
              };
            }
          ];

          console.configuration = {
            share_context = true;
          };
        };

        # Generic only; per-service collections live with the service that
        # produces the logs.
        hub.collections = [
          "crowdsecurity/linux"
          "crowdsecurity/base-http-scenarios"
          "crowdsecurity/http-cve"
          "crowdsecurity/http-dos"
          "crowdsecurity/whitelist-good-actors"
        ];
      };

      # Upstream's settings.console.enrollKeyFile runs `cscli console enroll`
      # unconditionally on every boot; keep it gated on a local marker so
      # restarts don't spam pending requests on app.crowdsec.net.
      systemd.services.crowdsec-online-setup = {
        description = "Enroll agent with the CrowdSec Console";
        after = [
          "crowdsec.service"
          "network-online.target"
        ];
        wants = [
          "crowdsec.service"
          "network-online.target"
        ];
        wantedBy = [ "multi-user.target" ];
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          User = config.services.crowdsec.user;
          Group = config.services.crowdsec.group;
          LoadCredential = "console-key:${config.sops.secrets.crowdsec_console_key.path}";
        };
        path = [ config.services.crowdsec.package ];
        script = ''
          key=$(cat "$CREDENTIALS_DIRECTORY/console-key")
          if [ -z "$key" ]; then
            echo "no console key configured; skipping Console enrollment"
            exit 0
          fi

          enrolled=/etc/crowdsec/.console-enrolled
          if [ -e "$enrolled" ]; then
            echo "already enrolled with the Console; skipping"
            exit 0
          fi

          cscli console enroll "$key"
          touch "$enrolled"
        '';
      };

      # /etc is ephemeral in the VM, so the enrolled marker never survives and
      # every run would leave a pending request on app.crowdsec.net.
      virtualisation.vmVariant.systemd.services.crowdsec-online-setup.enable = false;
    };
}
