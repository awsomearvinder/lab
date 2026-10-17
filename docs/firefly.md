# Firefly

This container runs Home Assistant (behind Caddy at `home.firefly.arvinderd.com`)
and can authenticate users via SSO against the `pocket-id` instance on herta, using
the [`hass-oidc-auth`](https://github.com/christiaangoossens/hass-oidc-auth)
component. That component is pinned in `firefly/configuration.nix` and installed
declaratively through `services.home-assistant.customComponents`, so no HACS or
manual file copying is involved; its Python runtime deps (`joserfc`, `aiofiles`)
are added via `services.home-assistant.extraPackages`.

One-time manual step is registering the client with Pocket ID:

1. Log into Pocket ID (`https://oidc.herta.arvinderd.com`) as admin and open
   **OIDC Clients** -> **Add OIDC Client**.
2. Set:
     - Name: `Home Assistant`
     - Callback URLs: `https://home.firefly.arvinderd.com/auth/oidc/callback`
     - Type: **Public Client** (PKCE, no client secret)
3. Copy the generated **Client ID** into `services.home-assistant.config.auth_oidc.client_id`
   in `firefly/configuration.nix`, replacing the placeholder.
4. Deploy with `just deploy firefly`.

The local username/password login is kept as a fallback (the component's welcome
screen offers both; `?skip_oidc_redirect=true` goes straight to it). Group-based
admin mapping and user-linking options are documented in the component's docs and
can be enabled under `auth_oidc.features` / `auth_oidc.roles`.
