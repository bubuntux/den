{ ... }:
{
  flake.modules.nixos.appa = {
    key = "den:nixos.appa#network";

    # den.lanOnly = true;

    # Static ULA on eno1, in addition to SLAAC-derived ULA and public
    # global addresses. Gives services a stable, short internal address
    # to bind to. The router already announces fdf9:ef45:81dc:2200::/64,
    # so this is reachable from any LAN host without extra routes.
    networking.interfaces.eno1 = {
      # Keep the stable EUI-64 address as the outbound source so
      # cloudflare-ddns does not rotate AAAA records every 24h.
      tempAddress = "disabled";
      ipv6.addresses = [
        {
          address = "fdf9:ef45:81dc:2200::a";
          # /128 avoids a kernel /64 route that collides with dhcpcd's RA route.
          prefixLength = 128;
        }
      ];
    };

    # Without this, NixOS's dhcpcd module auto-emits `noipv6rs` for
    # any interface with a manually declared IPv6 address, which kills
    # SLAAC on eno1 — the public 2605:… and router-announced ULA stop
    # renewing and disappear after the lease expires. Forcing IPv6rs=true
    # keeps dhcpcd soliciting RAs so the static ULA and SLAAC coexist.
    networking.dhcpcd.IPv6rs = true;

    # The default "any" lets SLAAC reach network-online.target seconds before
    # the IPv4 lease, and wg.service gives up on its IPv4-only endpoint first.
    networking.dhcpcd.wait = "ipv4";
  };
}
