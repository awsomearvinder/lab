# Pure mDNS/DNS-SD reflector for the main LAN <-> incus bridge boundary.
#
# Containers on the `default_network` bridge (10.120.3.0/24) sit on a
# different subnet than the physical LAN (`enp7s0`, 10.120.0.0/24).
# Link-local mDNS/multicast traffic (e.g. Matter `_matter._tcp` announcements
# from the IKEA DIRIGERA hub and border routers on the main LAN) never routes
# across that boundary by design. Herta is the only host attached to both, so
# it runs avahi in reflector mode: queries/announcements seen on one allowed
# interface are re-announced on the other.
{
  services.avahi = {
    enable = true;

    # Reflector-only role: nothing gets published, everything seen on an
    # allowed interface is reflected to all others (avahi-daemon.conf defaults
    # already disable publishing and user service publishing).
    settings = {
      reflector.enable-reflector = true;

      server.allow-interfaces = [
        "enp7s0" # main LAN, 10.120.0.0/24
        "default_network" # incus bridge, 10.120.3.0/24 (firefly etc.)
      ];

      server.use-ipv4 = true;
      server.use-ipv6 = true;
    };

    # NixOS firewall defaults block UDP 5353 on both interfaces otherwise.
    openFirewall = true;
  };

  # systemd-resolved also runs an mDNS stack by default (it binds UDP 5353 and
  # answers .local queries itself). Two competing stacks make discovery
  # unreliable -- avahi-daemon even warns about it at startup -- and resolved
  # does not reflect across interfaces, so it would silently swallow the very
  # queries the reflector needs to relay. Turn it off here so avahi is the
  # single mDNS responder on this host.
  services.resolved.settings.Resolve.MulticastDNS = false;
}