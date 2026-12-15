{ config, lib, ... }:
let
  # Hosts registered by `just wg-host`; each entry is
  # { host, publicKey, address }, where address is the host's /32 address
  # on the 10.130.0.0/24 mesh subnet. Every host runs a wg0 interface that
  # listens on a fixed port and peers with every other registered host, so
  # hosts (and the services behind them, e.g. Loki on herta) can talk over
  # wireguard instead of the public ddns hostnames.
  wg_servers = builtins.fromJSON (builtins.readFile ./wg_servers.json);

  # Services registered by `just wg-add`; each entry is
  # { service, host, publicKey }. The `host` machine terminates the
  # wireguard tunnel for that service; peers connect to it with the public
  # key recorded here.
  wg_services = builtins.fromJSON (builtins.readFile ./wg_services.json);

  # Peers of any given service.
  service_peers =
    service:
    builtins.filter (
      peer: builtins.elem peer.host config.custom.wireguard.provides.${service.service}.peers
    ) mesh_peers;

  hostname = config.networking.hostName;

  # This host's mesh entry (null until registered) and every other mesh host
  # as a peer.
  mesh_self = lib.findFirst (entry: entry.host == hostname) null wg_servers;
  mesh_peers = lib.filter (entry: entry.host != hostname) wg_servers;

  host_netdev = "wg0";
  # The mesh subnet; entries in wg_servers.json store only the last octet.
  host_subnet = "10.130.0";

  service_subnet = "10.130.1";

  # Services hosted on this machine, in list order. `just wg-add` only ever
  # appends, so the order (and therefore the port assigned below) is stable
  # across rebuilds. Service ports start above the mesh port so a host can
  # run both without colliding.
  host_services = lib.filter (service: service.host == hostname) wg_services;
  host_peers = builtins.filter (
    service: builtins.elem service.service config.custom.wireguard.requires
  ) wg_services;

  mk_service_netdev =
    service:
    lib.nameValuePair "wg-${service.service}" {
      netdevConfig = {
        Name = "wg-${service.service}";
        Kind = "wireguard";
        MTUBytes = 1420;
      };
      wireguardConfig = {
        ListenPort = service.port;
        PrivateKeyFile = config.age.secrets."wg-${service.service}".path;
      };
      wireguardPeers = lib.map (peer: {
        PublicKey = peer.publicKey;
        AllowedIPs = [ "${host_subnet}.${toString peer.address}/32" ];
      }) (service_peers service);
    };

  # The mesh interface: one per host, listening on the fixed mesh port.
  # Peers are the other registered hosts, reached over their ddns hostname;
  # each peer only owns its own /32, so AllowedIPs stays a single route.
  mesh_netdev_attr = lib.nameValuePair host_netdev {
    netdevConfig = {
      Name = host_netdev;
      Kind = "wireguard";
      MTUBytes = 1420;
    };
    wireguardConfig = {
      PrivateKeyFile = config.age.secrets."wireguard/${hostname}".path;
    };
    wireguardPeers = lib.map (peer: {
      PublicKey = peer.publicKey;
      Endpoint = "wireguard.${peer.host}.${config.networking.domain}:${toString peer.port}";
      AllowedIPs = [ "${service_subnet}.${toString peer.address}/32" ];
      PersistentKeepalive = 25;
    }) host_peers;
  };
in
{
  options = {
    custom.wireguard.provides = lib.mkOption {
      default = { };
      description = "The services that will be provided over wireguard on this server";
    };
    custom.wireguard.requires = lib.mkOption {
      default = [ ];
      description = "The services that will be consumed over wireguard on this server";
    };
  };
  config =
    let
      cfg = config.custom.wireguard;
    in
    {
      # The mesh is mandatory: every host needs a wg0 interface so it can
      # reach the other hosts and their services over wireguard.
      assertions = [
        {
          assertion = mesh_self != null;
          message = ''
            ${hostname} is not registered in lib/wg_servers.json, so it cannot
            join the wireguard mesh. Register it with `just wg-host ${hostname}`
            (run inside `nix develop`; needs wg + agenix) and rebuild.
          '';
        }
      ];

      # services.oink = lib.mkIf (cfg.provides != [ ]) {
      #   enable = true;
      #   domains = builtins.map (service: {
      #     domain = "${config.custom.ddns.domain}";
      #     subdomain = "wg.${service}";
      #   }) cfg.provides;
      # };

      # The mesh private key plus one key per service hosted on this machine.
      # Both are encrypted with agenix by the justfile recipes and decrypted
      # by systemd-networkd when the netdev comes up.
      age.secrets = lib.mkMerge (
        [
          {
            "wireguard/${hostname}" = {
              file = ../secrets/wireguard/${hostname}.age;
              owner = config.users.users.systemd-network.name;
            };
          }
        ]
        ++ lib.map (service: {
          "wg-${service.service}" = {
            file = ../secrets/wireguard/${service.service}.age;
            owner = config.users.users.systemd-network.name;
          };
        }) host_services
      );

      # systemd-networkd is off by default; hosts that need it enable it
      # themselves (see jingliu/router.nix). The mesh needs it on every host,
      # so switch it on globally; mkDefault keeps it overridable and leaves
      # hosts that already enable it (herta, jingliu) untouched.
      systemd.network.enable = lib.mkDefault true;

      # Enabling systemd-networkd mkDefault-enables systemd-resolved (see
      # networkd.nix), which asserts against networking.useHostResolvConf —
      # true by default for the LXC container module. A plain assignment beats
      # that mkDefault regardless of module order. DNS keeps working because
      # resolved's DNS defaults to networking.nameservers (the incus bridge
      # gateway on every container).
      networking.useHostResolvConf = false;

      # wg0 is up before the mesh is routable and must not be waited on at
      # boot (same as the nixpkgs wireguard module, wg-quick.nix).
      systemd.network.wait-online.ignoredInterfaces = [ host_netdev ];

      systemd.network.netdevs = lib.mkMerge [
        (lib.mkIf (mesh_self != null) (lib.listToAttrs [ mesh_netdev_attr ]))
        (lib.listToAttrs (builtins.map (service: mk_service_netdev service) host_services))
      ];

      # Give the mesh interface this host's registered /32 address.
      systemd.network.networks = lib.mkIf (mesh_self != null) (
        {
          "50-wg0" = {
            matchConfig.Name = host_netdev;
            routes = builtins.map (peer: {
              Destination = "${service_subnet}.${toString peer.address}";
              Scope = "link";
            }) host_peers;
            addresses = [
              {
                Address = "${host_subnet}.${toString mesh_self.address}/32";
                NFTSet = "address:inet:strict_wg_isolation:wg_${
                  builtins.replaceStrings [ "-" ] [ "_" ] host_netdev
                }";
              }
            ];
          };
        }
        // lib.mergeAttrsList (
          builtins.map (service: {
            "100-${service.service}" = {
              matchConfig.Name = "wg-${service.service}";
              routes = builtins.map (peer: {
                Destination = "${host_subnet}.${toString peer.address}";
                Scope = "link";
              }) (service_peers service);
              addresses = [
                {

                  Address = "${service_subnet}.${toString service.address}";
                  NFTSet = "address:inet:strict_wg_isolation:wg_${
                    builtins.replaceStrings [ "-" ] [ "_" ] service.service
                  }";
                }
              ];
            };
          }) host_services
        )
      );

      networking.firewall.trustedInterfaces =
        (builtins.map (service: "wg-${service.service}") host_services)
        ++ [ host_netdev ];
      networking.nftables.enable = true;
      networking.firewall.extraReversePathFilterRules = ''
        iifname "wg*" accept
      '';
      networking.nftables.ruleset = ''
        table inet strict_wg_isolation {
          set wg_${host_netdev} {
            type ipv4_addr
          }
          ${builtins.concatStringsSep "\n" (
            builtins.map (service: ''
              set wg_${builtins.replaceStrings [ "-" ] [ "_" ] service.service} {
                type ipv4_addr
              }
            '') host_services
          )}

          chain input {
            type filter hook input priority -10; policy accept;
            iif "lo" accept
            ${builtins.concatStringsSep "\n" (
              builtins.map (service: ''
                iifname == "wg-${service.service}" ip saddr { ${
                  builtins.concatStringsSep "," (
                    builtins.map (host: "${host_subnet}.${toString host.address}") (service_peers service)
                  )
                }} ip daddr @wg_${builtins.replaceStrings [ "-" ] [ "_" ] service.service} accept
              '') host_services
            )}

            ${builtins.concatStringsSep "\n" (
              builtins.map (
                service: "ip daddr @wg_${builtins.replaceStrings [ "-" ] [ "_" ] service.service} drop"
              ) host_services
            )}
          }
          chain forward {
            type filter hook forward priority -10; policy accept;
            oifname "wg*" drop
            iifname "wg*" drop
          }
        }
      '';
      systemd.services.systemd-networkd = {
        after = [ "nftables.service" ];
        wants = [ "nftables.service" ];
      };

      # Allow peers to reach the wireguard interfaces. (jingliu runs its own
      # nftables ruleset and disables the firewall there; inbound wireguard to
      # jingliu needs an explicit nftables accept.)
      networking.firewall.allowedUDPPorts = builtins.map (service: service.port) host_services;
    };
}
