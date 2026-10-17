{
  config,
  lib,
  pkgs,
  ...
}:

let
  # OpenID Connect / SSO auth provider for the Home Assistant login screen.
  # Pinned to release v1.4.0 (supports HA 2026.11's provider hook). Installed
  # declaratively via services.home-assistant.customComponents -- no HACS
  # needed; activation symlinks it into /data/custom_components/.
  hassOidcAuth = pkgs.stdenvNoCC.mkDerivation {
    pname = "hass-oidc-auth";
    version = "1.4.0";

    src = pkgs.fetchFromGitHub {
      owner = "christiaangoossens";
      repo = "hass-oidc-auth";
      rev = "v1.4.0";
      hash = "sha256-4Rr4v9vju8AEXqEB/J3O0hdcPqsHMhIOMUp0g6BHhE8=";
    };

    installPhase = ''
      runHook preInstall
      mkdir -p "$out"
      cp -r custom_components/auth_oidc "$out/"
      runHook postInstall
    '';

    # Marks this derivation as acceptable for services.home-assistant.customComponents,
    # which expects entries to expose `domain` and `propagatedBuildInputs`.
    passthru = {
      isHomeAssistantComponent = true;
      domain = "auth_oidc";
      propagatedBuildInputs = [ ];
    };
  };

  # Client ID of the "Home Assistant" OIDC client in Pocket ID on herta.
  oidcClientId = "38299bfb-1ccb-41d8-847e-eaa63c3ec74a";
in

{
  imports = [
    ../lib/base.nix
  ];

  # Enable DDNS for the firefly container.
  custom.ddns.enable = true;
  custom.wireguard.provides = [ ];
  custom.wireguard.requires = [ ];

  networking.hostName = "firefly";

  # Use a dedicated system user for Home Assistant.
  # (Removed homeassistant user/group definition as requested)

  # Home Assistant Core configuration.
  services.home-assistant = {
    enable = true;
    customComponents = [ hassOidcAuth ];
    # Runtime requirements of auth_oidc (HA runs with --skip-pip, so these
    # must be present in the Python environment up front).
    extraPackages = ps: [
      ps.joserfc
      ps.aiofiles
    ];
    config = {
      homeassistant = {
        external_url = "https://home.firefly.arvinderd.com";
        internal_url = "http://10.120.3.184:8123";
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
        # Optional: grant HA admin rights to members of a Pocket ID group.
        # roles = {
        #   admin = "ha_admins";
        # };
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

  services.caddy = {
    enable = true;
    package = pkgs.caddy;
    acmeCA = "https://bronya.arvinderd.com/acme/ACME/directory";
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
