{ self, inputs, ... }:
{
  flake.modules.nixos.vpn-confinement-tvh =
    { config, ... }:
    {
      key = "den:nixos.vpn-confinement-tvh";
      imports = [
        self.modules.nixos.sops
        inputs.vpn-confinement.nixosModules.default
      ];

      # secrets/appa.yaml must contain `wireguard_config_tvh_es` and
      # `wireguard_config_tvh_mx` keys, each a full wg-quick body (Interface +
      # Peer) for the Spain and Mexico streamlink exits. Paste via
      # `sops secrets/appa.yaml`.
      #
      # Independent circuits from the `wg` namespace defined in
      # [[vpn-confinement]] (used by the *arr / qbittorrent stack), so
      # streaming traffic doesn't share an exit IP with torrenting.
      sops.secrets.wireguard_config_tvh_es = {
        sopsFile = "${self}/secrets/appa.yaml";
        restartUnits = [
          "tvh-es.service"
          "tvh-es-tunnel.service"
        ];
      };
      sops.secrets.wireguard_config_tvh_mx = {
        sopsFile = "${self}/secrets/appa.yaml";
        restartUnits = [
          "tvh-mx.service"
          "tvh-mx-tunnel.service"
        ];
      };

      # Every per-namespace resource is keyed off the namespace name and bridge
      # IP (netns, wg + bridge + veth interfaces, iptables chain, resolv.conf,
      # unit, /24 host route), so wg (.15.x), tvh-es (.16.x) and tvh-mx (.17.x)
      # share nothing. `veth-<name>-br` lands at 14 chars, just under IFNAMSIZ
      # (15) -- longer namespace names truncate and collide silently.
      vpnNamespaces = {
        tvh-es = {
          enable = true;
          wireguardConfigFile = config.sops.secrets.wireguard_config_tvh_es.path;
          namespaceAddress = "192.168.16.1";
          bridgeAddress = "192.168.16.5";
          namespaceAddressIPv6 = "fd93:9701:1d01::2";
          bridgeAddressIPv6 = "fd93:9701:1d01::1";
        };
        tvh-mx = {
          enable = true;
          wireguardConfigFile = config.sops.secrets.wireguard_config_tvh_mx.path;
          namespaceAddress = "192.168.17.1";
          bridgeAddress = "192.168.17.5";
          namespaceAddressIPv6 = "fd93:9701:1d02::2";
          bridgeAddressIPv6 = "fd93:9701:1d02::1";
        };
      };
    };
}
