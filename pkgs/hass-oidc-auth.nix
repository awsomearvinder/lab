# OpenID Connect / SSO auth provider for the Home Assistant login screen.
# Pinned to a release tag so CI (nix-update) can bump rev + hash automatically;
# expose it under flake `packages` to keep it discoverable for the bumper.
# Installed declaratively via services.home-assistant.customComponents -- no
# HACS needed; activation symlinks it into /data/custom_components/.
{ pkgs }:

pkgs.stdenvNoCC.mkDerivation {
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
}