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

## PyScript

[PyScript](https://github.com/custom-components/pyscript) (the HACS custom
integration, *not* pyscript.net the web framework) lets you write Home
Assistant triggers and automations in plain Python: state is bound to ordinary
variables, HA services are callable as functions, and functions can be
decorated with time/state/event triggers. It's pinned declaratively in
`pkgs/pyscript.nix` (currently release `3.0.1`, which supports HA 2026.5+;
this container runs HA 2026.11) and installed through
`services.home-assistant.customComponents`, exactly like `hass-oidc-auth`.

Runtime dependencies: the component's `manifest.json` declares
`croniter>=6.0.0` and `watchdog>=6.0.0`; since HA runs with `--skip-pip`, they
are added via `services.home-assistant.extraPackages` in
`firefly/configuration.nix`. `aiohttp` (used by the webhook decorator) is
already an HA core dependency, so it needs no extra pin.

Configuration and scripts:

- Settings live under `pyscript:` in `services.home-assistant.config`:
  `allow_all_imports = false` keeps upstream's restrictive import policy (only
  a whitelist of modules — `datetime`, `math`, `json`, `statistics`, … — can be
  imported by scripts), and `hass_is_global = false` matches the default. Both
  are set explicitly in `firefly/configuration.nix` so the policy is visible.
- Upstream loads every `*.py` under `<config>/pyscript`, which on this host is
  `/data/pyscript`. The example scripts live version-controlled in
  `firefly/pyscript/` and are copied into `/data/pyscript` on every HA start by
  an `ExecStartPre` rule in `firefly/configuration.nix`.
- The optional Jupyter kernel (`hass-pyscript-jupyter`) is deliberately not
  installed; enabling it would need an extra component plus an admin long-lived
  access token, and its traffic is unencrypted (see the 3.0.1 release notes).

No one-time manual steps: unlike the OIDC client registration above, PyScript
needs no external account or UI click — everything lands with `just deploy
firefly`. After deploying, the `pyscript.hello_world` service from
`firefly/pyscript/hello.py` shows up under Developer tools -> Actions.

## Matter over Thread

Matter support runs via [`services.matterjs-server`](https://search.nixos.org/options?query=services.matterjs-server)
from nixpkgs. It is a
WebSocket-based Matter controller that listens on `127.0.0.1:5580`; Home Assistant
runs in this same LXC and connects to it over loopback, so nothing needs to be
exposed through the firewall.

The IKEA DIRIGERA hub on the main LAN acts as the Thread border router and exposes
its devices to Home Assistant as a Matter bridge.

One-time manual step after deploying:

1. Open HA -> **Settings** -> **Devices & services** -> **Add Integration** -> **Matter**.
2. Deselect **Use the official Matter Server app**, select **Submit**.
3. Enter `ws://127.0.0.1:5580` as the Matter server URL.
4. In the IKEA Home smart app, open the DIRIGERA hub's device page and copy its
   pairing code (**Settings** -> **Security** or via the device's **Share/QR** screen).
5. Use **Add device** in HA with that code to pair the hub; everything already on
   the hub then shows up in HA through it.

Notes:

- mDNS from the main LAN cannot route into the `10.120.3.0/24` container subnet on
  its own (link-local multicast). Herta runs avahi-daemon in reflector mode
  (`herta/applications/mdns.nix`) between `enp7s0` and the incus `default_network`
  bridge so Matter device discovery crosses the boundary. The same module also
  disables systemd-resolved's own mDNS stack on herta (two competing responders
  make discovery unreliable, and resolved does not reflect across interfaces).
