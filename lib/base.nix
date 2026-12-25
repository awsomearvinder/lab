{ config, lib, ... }:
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

  networking.useDHCP = false;
  networking.useNetworkd = lib.mkIf config.boot.isContainer (lib.mkDefault true);
  networking.defaultGateway.interface = lib.mkIf config.boot.isContainer (lib.mkDefault "eth0");
  # Open ssh in the firewall.
  networking.firewall.allowedTCPPorts = [ 22 ];
}
