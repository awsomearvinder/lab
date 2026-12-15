{
  config,
  lib,
  pkgs,
  ...
}:

let
  # OpenID Connect / SSO auth provider for the Home Assistant login screen.
  # Defined in pkgs/hass-oidc-auth.nix so CI (nix-update) can find and bump it.
  hassOidcAuth = import ../pkgs/hass-oidc-auth.nix { inherit pkgs; };

  # Python scripting for Home Assistant (custom-components/pyscript, not
  # pyscript.net). Defined in pkgs/pyscript.nix so CI (nix-update) can bump it.
  pyscript = import ../pkgs/pyscript.nix { inherit pkgs; };

  # Client ID of the "Home Assistant" OIDC client in Pocket ID on herta.
  oidcClientId = "38299bfb-1ccb-41d8-847e-eaa63c3ec74a";
in

{
  imports = [
    ../lib/base.nix
  ];

  # Enable DDNS for the firefly container.
  custom.ddns.enable = true;

  networking.hostName = "firefly";
  networking.interfaces.eth0.ipv4.addresses = [
    {
      address = "10.120.3.7";
      prefixLength = 24;
    }
  ];
  networking.defaultGateway.address = "10.120.3.1";
  networking.nameservers = [ "10.120.3.1" ];

  # Use a dedicated system user for Home Assistant.
  # (Removed homeassistant user/group definition as requested)

  # Home Assistant Core configuration.
  services.home-assistant = {
    enable = true;
    customComponents = [
      hassOidcAuth
      pyscript
    ];
    # Runtime requirements of auth_oidc and pyscript (HA runs with --skip-pip,
    # so these must be present in the Python environment up front). The pyscript
    # ones come from its manifest.json: croniter for cron-based time triggers,
    # watchdog for script auto-reload. aiohttp is imported by pyscript's webhook
    # decorator but is already an HA core dependency, so it needs no pin here.
    extraPackages = ps: [
      ps.joserfc # auth_oidc
      ps.aiofiles # auth_oidc
      ps.croniter # pyscript
      ps.watchdog # pyscript
    ];
    config = {
      mobile_app = { };
      homeassistant = {
        external_url = "https://home.herta.arvinderd.com";
        internal_url = "https://home.firefly.arvinderd.com";
      };
      frontend = {
        themes = "!include_dir_merge_named themes";
      };
      automation = "!include automations.yaml";
      script = "!include scripts.yaml";
      scene = "!include scenes.yaml";
      # SSO login against the Pocket ID instance on herta
      # (https://oidc.herta.arvinderd.com). One-time manual step: create an
      # OIDC client in the Pocket ID admin UI ("OIDC Clients" -> "Add OIDC
      # Client") with:
      #   - Name: Home Assistant
      #   - Callback URLs: https://home.firefly.arvinderd.com/auth/oidc/callback
      #   - Type: Public Client (PKCE; no client secret)
      # Then paste the generated Client ID into `client_id` below and deploy.
      # See docs/README.md for details.
      auth_oidc = {
        client_id = oidcClientId;
        discovery_url = "https://oidc.herta.arvinderd.com/.well-known/openid-configuration";
        display_name = "Pocket ID";
        claims = {
          display_name = "display_name";
          username = "preferred_username";
          groups = "groups";
        };
        roles = {
          admin = "ha_admins";
          user = "ha_users";
        };
      };
      # PyScript Python scripting (https://github.com/custom-components/pyscript):
      # write triggers/automations in plain Python. Scripts live in
      # <config>/pyscript (= /data/pyscript here); firefly/pyscript/ in this repo
      # is copied there on every HA start -- see the ExecStartPre rule under
      # systemd.services.home-assistant. Both options are upstream's defaults,
      # set explicitly so the policy is visible: with allow_all_imports false only
      # a small whitelist of modules (datetime, math, json, statistics, ...; see
      # ALLOWED_IMPORTS in the component's const.py) may be imported by scripts,
      # and hass is not exposed as a Python global. The optional Jupyter kernel
      # (hass-pyscript-jupyter) is deliberately not installed here.
      pyscript = {
        allow_all_imports = false;
        hass_is_global = false;
      };
      # NOTE: As of HA 2026.x, the `http:` YAML config is migrated into the
      # storage-based config (/data/.storage/http) exactly once and ignored on
      # every subsequent boot. This block therefore only takes effect on a
      # fresh install (empty /data); on existing systems the live settings are
      # stored in .storage/http and must be edited there or via the UI.
      http = {
        use_x_forwarded_for = true;
        trusted_proxies = [
          "127.0.0.1"
          "::1"
          "10.120.0.0/24"
        ];
      };
    };
    configDir = "/data";
  };

  # Ensure /data is owned by hass.
  systemd.tmpfiles.rules = [
    "d /data 0755 hass hass"
    "d /data/.homeassistant 0750 hass hass"
  ];

  # Copy the PyScript scripts from firefly/pyscript/ into
  # <config>/pyscript (upstream pyscript loads every *.py in that folder) on
  # every Home Assistant start, so adding a script is just a commit + deploy.
  systemd.services.home-assistant.serviceConfig.ExecStartPre = [
    "${pkgs.coreutils}/bin/ln -sfn ${./pyscript} /data/pyscript"
  ];

  # Matter-over-Thread support for Home Assistant.
  #
  # The IKEA DIRIGERA hub on the main LAN is the Thread border router and
  # exposes its devices to Home Assistant as a Matter bridge, so this
  # container needs no 802.15.4 radio or OpenThread stack - the Matter
  # server only requires normal IP reachability (firefly already has that
  # via herta/jingliu).
  #
  # The service binds to loopback only (defaults: 127.0.0.1:5580); HA runs in
  # this same container and connects over localhost, so no firewall changes
  # are needed.
  services.matterjs-server = {
    enable = true;
    extraArgs = [ "--primary-interface=eth0" ];
  };

  services.avahi = {
    enable = true;
    nssmdns6 = true;
    openFirewall = true;
  };

  services.caddy = {
    enable = true;
    package = pkgs.caddy;
    acmeCA = "https://bronya.arvinderd.com/acme/ACME/directory";
    extraConfig = ''
      {
        servers {
          trusted_proxies static 10.120.3.1/24 10.120.0.101/32
        }
      }
    '';
    virtualHosts."home.firefly.arvinderd.com" = {
      extraConfig = ''
        reverse_proxy localhost:8123 {
          header_up Host {host}
          header_up X-Forwarded-Proto https
          header_up X-Real-Ip {remote_host}
          header_up X-Forwarded-For "{remote_host}"
        }
      '';
    };
  };

  # Open ports for Home Assistant (default 8123) and Caddy (80, 443).
  networking.firewall.allowedTCPPorts = [
    8123
    80
    443
  ];

  assertions = [
    {
      assertion = oidcClientId != "REPLACE_WITH_POCKET_ID_CLIENT_ID";
      message = ''
        services.home-assistant.config.auth_oidc.client_id still contains the placeholder.
        Create a "Home Assistant" OIDC client in Pocket ID (Public Client + PKCE, callback
        https://home.firefly.arvinderd.com/auth/oidc/callback) and set the real Client ID.
      '';
    }
  ];

}
