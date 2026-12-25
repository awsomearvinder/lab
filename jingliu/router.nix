{
  config,
  ...
}:
let
  lanGatewayIpv4 = "10.120.0.1";
  lanInterface = "enp2s0";
  wanInterface = "enp1s0";
  lanCIDR = "24";
  lanUlaGateway = "fd8c:ac79:8818::1";
  lanGuaGateway = "2a11:6c7:2001:cc00::1";

  physicalServerInterface = "vlan2-phys-serv";
  physicalServerIpv4 = "10.120.2.1";
  physicalServerCIDR = "24";
  physicalServerUlaGateway = "fd8c:ac79:8818:2::1";
  physicalServerGuaGateway = "2a11:6c7:2001:cc02::1";

  iotInterface = "vlan5-iot";
  iotIpv4 = "10.120.5.1";
  iotCIDR = "24";
  iotUlaGateway = "fd8c:ac79:8818:5::1";
  iotGuaGateway = "2a11:6c7:2001:cc05::1";

  route64Gateway = "2a11:6c7:f03:163::1";
  route64Address = "2a11:6c7:f03:163::2";

  jingliuIp = "10.120.0.1";
  hertaIp = "10.120.2.2";
  hertaIpv6 = "2a11:6c7:2001:cc02:3256:fff:fe20:8f18";
  fireflyIpv6 = "2a11:6c7:2001:cc01:1266:6aff:fefd:4b8";

  # We provbably want to be able to name these addresses somewhere.
  # Since these are actually stored in NixOS confs, we could probably import
  # them dynamically from somewhere based off of hostname in the host confs,
  # and query them via something like ${config.hosts.akivili.address} or something.
  # Ditto for the above dnsServer.
  omadaController = "10.120.3.5";
in
{
  boot.kernel.sysctl = {
    "net.ipv4.conf.all.forwarding" = 1;
    "net.ipv6.conf.all.forwarding" = 1;
    "net.ipv6.conf.${wanInterface}.accept_ra" = 2;
    "net.ipv6.conf.${wanInterface}.autoconf" = 1;
    "net.ipv6.conf.${wanInterface}.accept_ra_pinfo" = 1;
  };
  systemd.network.enable = true;

  systemd.network.netdevs.management_vlan = {
    netdevConfig.Name = "vlan0-omada";
    netdevConfig.Kind = "vlan";
    vlanConfig.Id = 100;
  };
  systemd.network.netdevs.physical_server_vlan = {
    vlanConfig.Id = 2;
    netdevConfig.Name = "${physicalServerInterface}";
    netdevConfig.Kind = "vlan";
  };
  systemd.network.netdevs.iot_vlan = {
    vlanConfig.Id = 5;
    netdevConfig.Name = "${iotInterface}";
    netdevConfig.Kind = "vlan";
  };

  systemd.network.networks."0-wan" = {
    matchConfig.Name = "${wanInterface}";
    networkConfig.DHCP = "ipv4";
    networkConfig.DHCPServer = false;
    networkConfig.IPv6AcceptRA = false;
    networkConfig.IPv6SendRA = false;
    linkConfig.RequiredForOnline = true;
  };
  systemd.network.networks."10-lan" = {
    matchConfig.Name = "${lanInterface}";
    linkConfig.RequiredForOnline = true;
    addresses = [
      { Address = "${lanGatewayIpv4}/${lanCIDR}"; }
      { Address = "${lanUlaGateway}/64"; }
      { Address = "${lanGuaGateway}/64"; }
    ];
    networkConfig.DHCP = false;
    networkConfig.DHCPServer = true;
    networkConfig.IPv6AcceptRA = false;
    networkConfig.ConfigureWithoutCarrier = true;
    networkConfig.IPv6SendRA = false;
    networkConfig.DNS = "${jingliuIp}";
    networkConfig.VLAN = [
      config.systemd.network.netdevs.management_vlan.netdevConfig.Name
      config.systemd.network.netdevs.physical_server_vlan.netdevConfig.Name
      config.systemd.network.netdevs.iot_vlan.netdevConfig.Name
    ];
    ipv6Prefixes = [
      {
        AddressAutoconfiguration = true;
        OnLink = true;
        Prefix = "${lanGuaGateway}/64";
      }
      {
        AddressAutoconfiguration = true;
        OnLink = true;
        Prefix = "${lanUlaGateway}/64";
      }
    ];
    dhcpServerConfig.SendOption = "138:ipv4address:${omadaController}";
    dhcpServerConfig.EmitDNS = "yes";
    dhcpServerConfig.DNS = "${jingliuIp}";
    networkConfig.IPMasquerade = "ipv4";
    # 1-100 is reserved.
    dhcpServerConfig.PoolSize = 99;
    dhcpPrefixDelegationConfig.SubnetId = 0;
  };
  systemd.network.networks."200-physical_server_vlan" = {
    matchConfig.Name = "${physicalServerInterface}";
    addresses = [
      { Address = "${physicalServerIpv4}/${physicalServerCIDR}"; }
      { Address = "${physicalServerUlaGateway}/64"; }
      { Address = "${physicalServerGuaGateway}/64"; }
    ];
    networkConfig.DHCP = false;
    networkConfig.DHCPServer = false;
    networkConfig.IPv6AcceptRA = false;
    networkConfig.ConfigureWithoutCarrier = true;
    networkConfig.IPv6SendRA = false;
    networkConfig.DNS = "${jingliuIp}";
  };
  systemd.network.networks."300-IoT_vlan" = {
    matchConfig.Name = "${iotInterface}";
    addresses = [
      { Address = "${iotIpv4}/${iotCIDR}"; }
      { Address = "${iotUlaGateway}/64"; }
      { Address = "${iotGuaGateway}/64"; }
    ];
    networkConfig.DHCP = false;
    networkConfig.DHCPServer = true;
    networkConfig.IPv6AcceptRA = true;
    networkConfig.IPv6SendRA = false;
    networkConfig.ConfigureWithoutCarrier = true;
    ipv6AcceptRAConfig = {
      UseGateway = false;
      UseAutonomousPrefix = false;
    };
    networkConfig.DNS = "${jingliuIp}";
  };
  systemd.network.networks."50-omada" = {
    matchConfig.Name = config.systemd.network.netdevs.management_vlan.netdevConfig.Name;
    networkConfig = {
      Address = "10.120.4.1/24";
    };
    networkConfig.DHCPServer = true;
    dhcpServerConfig.SendOption = "138:ipv4address:${omadaController}";
    dhcpServerConfig.EmitDNS = "yes";
    dhcpServerConfig.DNS = "${jingliuIp}";
  };
  systemd.network.networks."20-eno4" = {
    matchConfig.Name = "eno4";
    linkConfig.RequiredForOnline = false;
  };
  systemd.network.networks."25-${lanInterface}" = {
    matchConfig.Name = "${lanInterface}";
    linkConfig.RequiredForOnline = false;
  };
  systemd.network.netdevs."30-wireguard-route64" = {
    netdevConfig = {
      Name = "route64";
      Kind = "wireguard";
      MTUBytes = 1420;
    };
    wireguardConfig = {
      PrivateKeyFile = "${config.age.secrets.wireguardKey.path}";
    };
    wireguardPeers = [
      {
        PublicKey = "j6+IH1aFUqgjQn+pE+3v7WzJSpcqA5KTk3JRcea1TiM=";
        AllowedIPs = "::/0";
        Endpoint = "23.150.41.118:20060";
        PersistentKeepalive = 15;
      }
    ];
  };
  age.secrets.wireguardKey.file = ../secrets/jingliu_wireguard.age;
  age.secrets.wireguardKey.owner = config.users.users.systemd-network.name;
  systemd.network.networks."40-route64" = {
    matchConfig.Name = "route64";
    linkConfig.RequiredForOnline = true;
    addresses = [
      { Address = "${route64Address}/64"; }
    ];
    routes = [
      {
        Gateway = "${route64Gateway}";
        Destination = "::/0";
      }
    ];
  };

  services.caddy.acmeCA = "https://bronya.arvinderd.com/acme/ACME/directory";

  networking.useDHCP = false;
  networking.firewall.enable = false;
  networking.nftables.enable = true;
  networking.nftables.checkRuleset = true;
  networking.nftables.ruleset = ''
    define INTERNAL = { "podman0", "${lanInterface}", "${physicalServerInterface}", "eno4" }
    define HERTA = "${hertaIpv6}"
    define HERTA_VMS = { 2a11:6c7:2001:cc01::/64 }
    define WORLD = { "${wanInterface}", "route64" }

    table ip portforwards {
      chain PREROUTING {
        type nat hook prerouting priority -100;

        iifname $WORLD tcp dport 80 dnat ${hertaIp}:80
        iifname $WORLD tcp dport 443 dnat ${hertaIp}:443
        iifname $WORLD udp dport 443 dnat ${hertaIp}:443
        iifname $WORLD tcp dport 25565 dnat 10.120.3.2:25565
        iifname $WORLD tcp dport 25567 dnat 10.120.3.2:25567
        iifname $WORLD tcp dport 25568 dnat 10.120.3.2:25568
      }
    }

    table ip6 FW {
        chain FORWARD {
            type filter hook forward priority filter; policy drop;
            ct state established,related accept
            iifname $INTERNAL oifname $INTERNAL counter accept
            ct state invalid counter log prefix "INVALID: " level warn drop
            iifname $INTERNAL oifname $WORLD counter accept
            iifname $INTERNAL ip6 daddr $HERTA_VMS counter accept

            ip6 saddr ${fireflyIpv6} oifname ${iotInterface} counter accept
            ip6 daddr $HERTA counter accept
            meta l4proto ipv6-icmp counter accept
        }
        chain INCOMING {
            type filter hook input priority filter; policy accept;
            iifname "lo" accept
            tcp dport 22 accept
            tcp dport { 80, 443 } accept

            # BGP
            iifname $INTERNAL tcp dport 179 counter accept

            # LDAP
            iifname $INTERNAL tcp dport { 6360, 3890 } accept
            tcp dport { 80, 443 } accept

            # DNS
            iifname $INTERNAL tcp dport { 53 } accept
            iifname $INTERNAL udp dport { 53 } accept
            udp dport mdns accept

            meta l4proto ipv6-icmp accept
            ct state established,related accept
            ct state invalid counter drop
            counter
        }

        chain OUTGOING {
            type filter hook output priority filter; policy accept;
        }
    }

    table ip FW {
       chain FORWARD {
            type filter hook forward priority filter; policy drop;
            ct state established,related accept
            ct state invalid counter drop
            iifname $INTERNAL oifname $WORLD counter accept
            iifname $INTERNAL oifname "podman0" counter accept
            ip daddr ${hertaIp} accept
            ip daddr 10.120.3.0/24 accept
            ip daddr 10.120.2.0/24 accept

            iifname "${config.systemd.network.netdevs.management_vlan.netdevConfig.Name}" ip daddr ${omadaController} counter accept
            meta l4proto icmp accept
            counter
       }
      chain INCOMING {
          type filter hook input priority filter; policy drop;
          ct state established,related accept
          ct state invalid counter drop
          meta iifname "lo" accept

          # DNS
          iifname $INTERNAL tcp dport { 53 } accept
          iifname $INTERNAL udp dport { 53 } accept
          iifname $INTERNAL tcp dport { 22 } accept
          iifname $INTERNAL tcp dport { 443 } accept
          iifname $INTERNAL udp dport { 443 } accept
          iifname $INTERNAL tcp dport { 80 } accept

          iifname $INTERNAL tcp dport { 29810, 29811-29817, 8043, 8843, 8088 } accept
          iifname $INTERNAL udp dport { 19810, 27001, 29810, 29811-29817 } accept
          udp dport 67 accept
          meta l4proto icmp accept
          counter
      }
      chain OUTGOING {
          type filter hook output priority filter; policy accept;
      }
    }

    table ip NAT {
      chain NAT {
        type nat hook postrouting priority srcnat; policy accept;

        ip saddr 10.120.3.0/24 oifname $WORLD masquerade
        ip saddr 10.120.2.0/24 oifname $WORLD masquerade
        ip saddr 10.120.0.0/24 oifname $WORLD masquerade
      }
    }

  '';

  services.resolved.enable = true;

  services.frr.bgpd = {
    enable = true;
    options = [
      "--listenon ${lanGuaGateway}" # Only listen on ULA.
    ];
  };
  services.frr = {
    config = ''
      interface ${lanInterface}
        no ipv6 nd suppress-ra
        ipv6 nd prefix ${lanGuaGateway}/64
        ipv6 nd ra-lifetime 1800
        ipv6 nd ra-interval 60
        ipv6 nd mtu 1420
        ipv6 nd rdnss ${lanUlaGateway} 1800
      interface ${physicalServerInterface}
        no ipv6 nd suppress-ra
        ipv6 nd prefix ${physicalServerGuaGateway}/64
        ipv6 nd prefix ${physicalServerUlaGateway}/64
        ipv6 nd ra-lifetime 1800
        ipv6 nd ra-interval 60
        ipv6 nd mtu 1420
        ipv6 nd rdnss ${physicalServerUlaGateway} 1800
      interface ${iotInterface}
        no ipv6 nd suppress-ra
        ipv6 nd prefix ${iotGuaGateway}/64
        ipv6 nd prefix ${iotUlaGateway}/64
        ipv6 nd ra-lifetime 1800
        ipv6 nd ra-interval 60
        ipv6 nd mtu 1420
        ipv6 nd rdnss ${iotUlaGateway} 1800
      router bgp 4261420343
        no bgp default ipv4-unicast
        bgp router-id ${jingliuIp}
        neighbor ${hertaIpv6} capability extended-nexthop
        neighbor ${hertaIpv6} remote-as 4261420343

        address-family ipv6 unicast
          neighbor ${hertaIpv6} activate
        exit-address-family
        address-family ipv4 unicast
          neighbor ${hertaIpv6} activate
        exit-address-family
    '';
  };
  # Setup a reflector for matter devices on the iot network and physical server network.
  # This is going to be useful for firefly.
  services.avahi = {
    enable = true;

    settings = {
      reflector.enable-reflector = true;

      server.allow-interfaces = [
        "${iotInterface}"
        "${physicalServerInterface}"
      ];

      server.use-ipv4 = true;
      server.use-ipv6 = true;
    };
  };

  # systemd-resolved also runs an mDNS stack by default (it binds UDP 5353 and
  # answers .local queries itself). Two competing stacks make discovery
  # unreliable -- avahi-daemon even warns about it at startup -- and resolved
  # does not reflect across interfaces, so it would silently swallow the very
  # queries the reflector needs to relay. Turn it off here so avahi is the
  # single mDNS responder on this host.
  services.resolved.settings.Resolve.MulticastDNS = false;
  services.adguardhome = {
    enable = true;
    host = "127.0.0.1";
    allowDHCP = false;
    port = 19234;
    settings = {
      users = [
        {
          name = "admin";
          password = "$2y$10$6ZghUy5DK.0TSFpG/qdJ8.XrJjHcHmtq5q1dUa8NcPzdgSNvbDO.q";
        }
      ];
      dns = {
        bind_hosts = [
          # we block this using the fw, so we all good.
          "${jingliuIp}"
          "${lanUlaGateway}"
        ];
        port = 53;
      };
    };
  };
  services.caddy.virtualHosts."dns.jingliu.arvinderd.com".extraConfig = ''
    reverse_proxy http://127.0.0.1:19234 {
      
    }
  '';
}
