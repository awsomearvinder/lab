let
  bender = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAILNQHSuX71ZhzbtkBZV4RCHBdfZ+JUIR1hKfB9gRzlDE";

  jingliu = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAICeCZC34Of2S+i/RIc952MfTeGAIRn/FURhXPU4AxbxO";
  herta = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIGVu0peUl8J72Wd+bDbEtnvrAin0byGxZnVItlooh9tw";
  phainon = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIN0X+WEnvBOnVEhi7CbyaQnuNDNYhzHk1rIF1JHCSWzE";
  bronya = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIG87YNObxs/1xHyo0vLlJdlrUHfyOgJrgrJhyfefA7yX bender@desktop";
  seele = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIFTQTyPhHpa6vZmldpUFPyli1PUJ6CyFbWctViRpPxy8 bender@desktop";
  akivili = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIF4aceVn6ROH2DXNwIboSm1+k+xAgFuYwsSjwz8ugUec bender@desktop";
  anaxa = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIJS3jNiYzD1ZwuEV6r1CR+HlxikG2rHAwTFJFvtPGjG0 bender@desktop";
  firefly = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIIoIW7oY/cnrRy3ww1OfMmD4xjTOrhGcGOiFDZRvU4aa bender@desktop";
in
{
  "oinkKeyFile.age".publicKeys = [
    firefly
    anaxa
    akivili
    seele
    jingliu
    bender
    herta
    phainon
    bronya
  ];
  "oinkSecretKeyFile.age".publicKeys = [
    firefly
    anaxa
    akivili
    seele
    jingliu
    bender
    herta
    phainon
    bronya
  ];
  "technitium-admin-pass.age".publicKeys = [
    bender
    jingliu
  ];
  "ldap-default-pass.age".publicKeys = [
    bender
    herta
  ];
  "pocket-ldap-password.age".publicKeys = [
    bender
    herta
  ];
  "lldap-env.age".publicKeys = [
    bender
    herta
  ];
  "CF_API_KEY.age".publicKeys = [
    bender
    phainon
  ];
  "root_ca.crt".publicKeys = [
    bender
    bronya
  ];
  "intermediate.crt".publicKeys = [
    bender
    bronya
  ];
  "intermediate.key".publicKeys = [
    bender
    bronya
  ];
  "step.password".publicKeys = [
    bender
    bronya
  ];
  "jingliu_wireguard.age".publicKeys = [
    bender
    jingliu
  ];
  "booksEnv.age".publicKeys = [
    bender
    anaxa
  ];
  "shelfmark.age".publicKeys = [
    bender
    anaxa
  ];
  "grafana_admin_password.age".publicKeys = [
    bender
    herta
  ];
  "grafana_secret_key.age".publicKeys = [
    bender
    herta
  ];
  "wireguard/jingliu.age".publicKeys = [
    bender
    jingliu
  ];
  "wireguard/herta.age".publicKeys = [
    bender
    herta
  ];
  "wireguard/phainon.age".publicKeys = [
    bender
    phainon
  ];
  "wireguard/bronya.age".publicKeys = [
    bender
    bronya
  ];
  "wireguard/firefly.age".publicKeys = [
    bender
    firefly
  ];
  "wireguard/anaxa.age".publicKeys = [
    bender
    anaxa
  ];
  "wireguard/akivili.age".publicKeys = [
    bender
    akivili
  ];
  "wireguard/seele.age".publicKeys = [
    bender
    seele
  ];
  "wireguard/loki.age".publicKeys = [
    bender
    herta
  ];
}
