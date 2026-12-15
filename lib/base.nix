{ lib, ... }:
{
  imports = [
    ./ddns.nix
    ./wireguard.nix
    ./logging.nix
  ];

  users.users.root.openssh.authorizedKeys.keys = [
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAILNQHSuX71ZhzbtkBZV4RCHBdfZ+JUIR1hKfB9gRzlDE"
  ];
  networking.domain = lib.mkDefault "arvinderd.com";

  services.openssh.enable = true;
  services.openssh.settings.PermitRootLogin = "prohibit-password";

  networking.nftables.enable = true;

  security.pki.certificateFiles = [
    ./root_ca.crt
  ];

  # Open ssh in the firewall.
  networking.firewall.allowedTCPPorts = [ 22 ];
}
