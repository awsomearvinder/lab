{ config, lib, ... }:
let
  cfg = config.custom.logging;

  # Where Loki keeps its data; matches the services.loki.dataDir default.
  lokiDataDir = "/var/lib/loki";

  # Hosts registered by `just wg-host` (see lib/wireguard.nix). The log server
  # runs on herta; when it is in the mesh, alloy pushes to its wireguard
  # address instead of the public ddns hostname, so logs never leave the lab
  # over the internet. Entries store only the last octet of the /32.
  wg_servers = builtins.fromJSON (builtins.readFile ./wg_servers.json);
  herta_mesh = lib.findFirst (entry: entry.host == "herta") null wg_servers;

  # The log server runs on herta. Push over the wireguard mesh when herta is
  # registered there; otherwise fall back to its ddns hostname, which is
  # reachable from the lab LAN and incus containers.
  defaultPushUrl = "http://10.130.1.1:3100/loki/api/v1/push";

  # Grafana is served under <host>.arvinderd.com; ddns creates a wildcard
  # record for every host, so grafana.herta.arvinderd.com resolves
  # without any DNS changes.
  grafanaVhost = "grafana.${config.networking.hostName}.${config.networking.domain}";
in
{
  options.custom.logging = {
    server = {
      enable = lib.mkEnableOption "the Loki + Grafana log server";

      retention = lib.mkOption {
        type = lib.types.str;
        default = "720h";
        description = ''
          How long Loki keeps logs before the compactor deletes them,
          as a duration string (e.g. "720h" for 30 days).
        '';
      };

      address = lib.mkOption {
        type = lib.types.str;
        default = "127.0.0.1";
        description = ''
          What address to listen on for messages.
        '';
      };
    };

    client = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = ''
          Ship this host's journald logs to the central Loki server
          using Alloy.
        '';
      };

      pushUrl = lib.mkOption {
        type = lib.types.str;
        default = defaultPushUrl;
        description = ''
          Loki push endpoint that this host ships its logs to.
        '';
      };
    };
  };

  config = lib.mkMerge [
    (lib.mkIf cfg.server.enable {
      custom.wireguard.provides = {
        "loki" = {
          peers = builtins.map (peer: peer.host) (builtins.fromJSON (builtins.readFile ./wg_servers.json));
        };
      };
      services.loki = {
        enable = true;
        # Single-node configuration, based on Loki's local-config
        # reference plus a compactor section for retention.
        configuration = {
          auth_enabled = false;

          server = {
            http_listen_port = 3100;
            http_listen_address = cfg.server.address;
            grpc_listen_address = cfg.server.address;
            grpc_listen_port = 9096;
            log_level = "info";
            grpc_server_max_concurrent_streams = 1000;
          };

          common = {
            instance_addr = "${cfg.server.address}";
            path_prefix = lokiDataDir;
            storage = {
              filesystem = {
                chunks_directory = "${lokiDataDir}/chunks";
                rules_directory = "${lokiDataDir}/rules";
              };
            };
            replication_factor = 1;
            ring = {
              kvstore = {
                store = "inmemory";
              };
            };
          };

          query_range = {
            results_cache = {
              cache = {
                embedded_cache = {
                  enabled = true;
                  max_size_mb = 100;
                };
              };
            };
          };

          limits_config = {
            metric_aggregation_enabled = true;
            enable_multi_variant_queries = true;
            retention_period = cfg.server.retention;
          };

          schema_config = {
            configs = [
              {
                from = "2020-10-24";
                store = "tsdb";
                object_store = "filesystem";
                schema = "v13";
                index = {
                  prefix = "index_";
                  period = "24h";
                };
              }
            ];
          };

          pattern_ingester = {
            enabled = true;
            metric_aggregation = {
              loki_address = "${cfg.server.address}:3100";
            };
          };

          ruler = {
            alertmanager_url = "http://${cfg.server.address}:9093";
          };

          frontend = {
            encoding = "protobuf";
          };

          compactor = {
            working_directory = "${lokiDataDir}/compactor";
            compaction_interval = "10m";
            retention_enabled = true;
            retention_delete_delay = "2h";
            retention_delete_worker_count = 150;
            delete_request_store = "filesystem";
          };

          analytics = {
            reporting_enabled = false;
          };
        };
      };

      services.grafana = {
        enable = true;
        settings = {
          server = {
            # Caddy proxies to Grafana on loopback.
            http_addr = "127.0.0.1";
            domain = grafanaVhost;
            root_url = "https://${grafanaVhost}/";
          };
          security = {
            # File provider: keep credentials out of the Nix store.
            admin_password = "$__file{${config.age.secrets.grafana_admin_password.path}}";
            secret_key = "$__file{${config.age.secrets.grafana_secret_key.path}}";
          };
        };
        provision = {
          enable = true;
          datasources.settings = {
            apiVersion = 1;
            datasources = [
              {
                name = "Loki";
                type = "loki";
                access = "proxy";
                url = "http://${cfg.server.address}:3100";
                isDefault = true;
              }
            ];
          };
        };
      };

      age.secrets.grafana_admin_password = {
        file = ../secrets/grafana_admin_password.age;
        owner = "grafana";
        group = "grafana";
      };
      age.secrets.grafana_secret_key = {
        file = ../secrets/grafana_secret_key.age;
        owner = "grafana";
        group = "grafana";
      };

      # Serve Grafana through caddy; certificates come from caddy's
      # automatic HTTPS (the domain already resolves via ddns).
      services.caddy.virtualHosts.${grafanaVhost}.extraConfig = ''
        reverse_proxy http://127.0.0.1:3000
      '';

      # Loki's push/query endpoint; every host's alloy client pushes here.
      networking.firewall.allowedTCPPorts = [ 3100 ];
    })

    (lib.mkIf cfg.client.enable {
      services.alloy.enable = true;
      custom.wireguard.requires = [ "loki" ];

      environment.etc."alloy/config.alloy".text = ''
        // Ship this host's journal to the central Loki server.

        loki.source.journal "journal" {
          relabel_rules = loki.relabel.default.rules
          forward_to = [loki.write.default.receiver]

          labels = {
            host = "${config.networking.hostName}",
          }
        }

        loki.relabel "default" {
          forward_to = []

          rule {
            source_labels = ["__journal__systemd_unit"]
            target_label = "unit"
          }

          rule {
            source_labels = ["__journal__priority_keyword"]
            target_label = "level"
          }
        }

        loki.write "default" {
          endpoint {
            url = "${cfg.client.pushUrl}"
          }
        }
      '';
    })
  ];
}
