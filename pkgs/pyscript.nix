# Python scripting for Home Assistant: write automations/triggers in plain
# Python, with state bound to variables and services callable as functions.
# This is the HACS "Pyscript" component (custom-components/pyscript), NOT
# pyscript.net (the web-framework). Pinned to a release tag so CI (nix-update)
# can bump rev + hash automatically; expose it under flake `packages` to keep
# it discoverable for the bumper. Installed declaratively via
# services.home-assistant.customComponents -- no HACS needed; activation
# symlinks it into /data/custom_components/.
#
# Runtime requirements: manifest.json declares croniter>=6.0.0 and watchdog>=6.0.0
# (cron-based time triggers, script auto-reload). HA runs with --skip-pip here,
# so they are added via services.home-assistant.extraPackages in
# firefly/configuration.nix rather than propagatedBuildInputs below; aiohttp is
# already an HA core dependency, so it needs no extra pinning.
{ pkgs }:

pkgs.stdenvNoCC.mkDerivation {
  pname = "pyscript";
  version = "3.0.1";

  src = pkgs.fetchFromGitHub {
    owner = "custom-components";
    repo = "pyscript";
    # Upstream tags have no "v" prefix (unlike hass-oidc-auth's v-prefixed tags).
    rev = "3.0.1";
    hash = "sha256-wnBgA18H+F0i0wy0KQm1Zhk/KHeu9lJZKs5iXj8Ey/Y=";
  };

  installPhase = ''
    runHook preInstall
    mkdir -p "$out"
    cp -r custom_components/pyscript "$out/"
    runHook postInstall
  '';

  # Marks this derivation as acceptable for services.home-assistant.customComponents,
  # which expects entries to expose `domain` and `propagatedBuildInputs`.
  passthru = {
    isHomeAssistantComponent = true;
    domain = "pyscript";
    propagatedBuildInputs = [ ];
  };
}
