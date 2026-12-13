{ config, lib, ... }:
let
  wg_services = builtins.fromJSON (builtins.readFile "wg_services.json");
  wg_servers = builtins.fromJSON (builtins.readFile "wg_servers.json");
in
{
  options = {
    custom.wireguard.provides = lib.mkOption {
      default = [ ];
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
      services.oink = lib.mkIf (cfg.provides != [ ]) {
        enable = true;
        domains = builtins.map (service: {
          domain = "${config.custom.ddns.domain}";
          subdomain = "wg.${service}";
        }) cfg.provides;
      };
    };
}
