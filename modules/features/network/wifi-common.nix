{ self, ... }:
{
  flake.modules.nixos.wifi-common =
    { config, ... }:
    {
      key = "den:nixos.wifi-common";
      imports = [ self.modules.nixos.sops ];

      sops.secrets.wifi_home_ssid = {
        sopsFile = "${self}/secrets/common.yaml";
      };

      sops.secrets.wifi_home_psk = {
        sopsFile = "${self}/secrets/common.yaml";
      };

      sops.secrets.wifi_home_guest_ssid = {
        sopsFile = "${self}/secrets/common.yaml";
      };

      sops.secrets.wifi_home_guest_psk = {
        sopsFile = "${self}/secrets/common.yaml";
      };

      sops.secrets.wifi_elvifi_ssid = {
        sopsFile = "${self}/secrets/common.yaml";
      };

      sops.secrets.wifi_elvifi_psk = {
        sopsFile = "${self}/secrets/common.yaml";
      };

      sops.secrets.wifi_floriwifi_ssid = {
        sopsFile = "${self}/secrets/common.yaml";
      };

      sops.secrets.wifi_floriwifi_psk = {
        sopsFile = "${self}/secrets/common.yaml";
      };

      sops.templates."wifi-common-env".content = ''
        wifi_home_ssid=${config.sops.placeholder.wifi_home_ssid}
        wifi_home_psk=${config.sops.placeholder.wifi_home_psk}
        wifi_home_guest_ssid=${config.sops.placeholder.wifi_home_guest_ssid}
        wifi_home_guest_psk=${config.sops.placeholder.wifi_home_guest_psk}
        wifi_elvifi_ssid=${config.sops.placeholder.wifi_elvifi_ssid}
        wifi_elvifi_psk=${config.sops.placeholder.wifi_elvifi_psk}
        wifi_floriwifi_ssid=${config.sops.placeholder.wifi_floriwifi_ssid}
        wifi_floriwifi_psk=${config.sops.placeholder.wifi_floriwifi_psk}
      '';

      networking.networkmanager.ensureProfiles = {
        environmentFiles = [
          config.sops.templates."wifi-common-env".path
        ];

        profiles.home-wifi = {
          connection = {
            id = "$wifi_home_ssid";
            type = "wifi";
            autoconnect-priority = "10";
          };
          wifi = {
            ssid = "$wifi_home_ssid";
            mode = "infrastructure";
          };
          wifi-security = {
            key-mgmt = "sae";
            psk = "$wifi_home_psk";
          };
        };

        profiles.home-wifi-guest = {
          connection = {
            id = "$wifi_home_guest_ssid";
            type = "wifi";
            autoconnect-priority = "1";
          };
          wifi = {
            ssid = "$wifi_home_guest_ssid";
            mode = "infrastructure";
          };
          wifi-security = {
            key-mgmt = "sae";
            psk = "$wifi_home_guest_psk";
          };
        };

        profiles.elvifi = {
          connection = {
            id = "$wifi_elvifi_ssid";
            type = "wifi";
          };
          wifi = {
            ssid = "$wifi_elvifi_ssid";
            mode = "infrastructure";
          };
          wifi-security = {
            key-mgmt = "sae";
            psk = "$wifi_elvifi_psk";
          };
        };

        profiles.floriwifi = {
          connection = {
            id = "$wifi_floriwifi_ssid";
            type = "wifi";
          };
          wifi = {
            ssid = "$wifi_floriwifi_ssid";
            mode = "infrastructure";
          };
          wifi-security = {
            key-mgmt = "sae";
            psk = "$wifi_floriwifi_psk";
          };
        };
      };
    };
}
