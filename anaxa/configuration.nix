{ config, ... }: {
  networking.hostName = "anaxa";
  networking.interfaces.eth0.ipv4.addresses = [
    {
      address = "10.120.3.6";
      prefixLength = 24;
    }
  ];

  networking.defaultGateway.address = "10.120.3.1";
  networking.nameservers = [ "10.120.3.1" ];
  services.grimmory = {
    enable = true;
    port = 3000;
    host = "localhost";
    domain = "arvinderd.com";
    database.passwordFile = config.age.secrets.envFile.path;
    caddy.enable = false;
    nginx.enable = false;
  };
  services.shelfmark = {
    enable = true;
    environment = {
      DISABLE_LOCAL_AUTH = "true";
      OIDC_AUTO_REDIRECT = "true";
      ONBOARDING = "true";
      SESSION_COOKIE_SECURE = "true";
      CALIBRE_WEB_URL = "https://books.anaxa.arvinderd.com";
      OIDC_DISCOVERY_URL = "https://oidc.herta.arvinderd.com/.well-known/openid-configuration";
      OIDC_SCOPES = "oidc,email,profile,groups";
      OIDC_GROUP_CLAIM = "groups";
      OIDC_ADMIN_GROUP = "shelfmark_admins";
    };
  };
  services.flaresolverr = {
    enable = true;
    port = 8191;
  };
  systemd.services.shelfmark.serviceConfig.EnvironmentFile = config.age.secrets.shelfmark.path;
  age.secrets.shelfmark.file = ../secrets/shelfmark.age;
  services.caddy = {
    enable = true;
    acmeCA = "https://bronya.arvinderd.com/acme/ACME/directory";
    openFirewall = true;
    virtualHosts = {
      "books.anaxa.arvinderd.com" = {
        extraConfig = ''
          reverse_proxy "http://localhost:3000" {
            
          }
        '';
      };
      "shelf.anaxa.arvinderd.com" = {
        extraConfig = ''
          reverse_proxy "http://localhost:${config.services.shelfmark.environment.FLASK_PORT}" {
            
          }
        '';
      };
    };
  };
  age.secrets.envFile.file = ../secrets/booksEnv.age;
  age.secrets.envFile.owner = config.services.grimmory.user;
  system.stateVersion = "26.11";
}
