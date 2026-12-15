{
  description = "A very basic flake";

  inputs = {
    nixpkgs.url = "github:nixos/nixpkgs?ref=nixos-unstable-small";
    agenix.url = "github:ryantm/agenix";
    proxmox-nixos.url = "github:SaumonNet/proxmox-nixos";
    vpn-confinement.url = "github:Maroka-chan/VPN-Confinement";
    nix-minecraft.url = "github:Infinidoge/nix-minecraft";
  };

  outputs =
    {
      self,
      nixpkgs,
      agenix,
      proxmox-nixos,
      vpn-confinement,
      nix-minecraft,
    }:
    let
      system = "x86_64-linux";
      pkgs = import nixpkgs { inherit system; };
    in
    {

      # Packages here are opt-in for automated version bumps: the
      # derivation-bump workflow runs `nix-update --flake` over every one and
      # opens a PR when a newer upstream release exists. Keep one derivation
      # per file (pkgs/<name>.nix) so nix-update's search-and-replace stays safe.
      # Packages without a `version` attribute are skipped by
      # `just update-derivations` (they track the nixpkgs pin, not upstream).
      packages.${system} = {
        hass-oidc-auth = import ./pkgs/hass-oidc-auth.nix { inherit pkgs; };
        pyscript = import ./pkgs/pyscript.nix { inherit pkgs; };
        lxc-build-image = import ./pkgs/lxc-build-image.nix { inherit pkgs; };
      };

      devShells.${system}.default = pkgs.mkShell {
        packages = [
          pkgs.opentofu
          pkgs.incus
          pkgs.just
          pkgs.squashfsTools
          pkgs.dotenvx
          pkgs.wireguard-tools
          agenix.outputs.packages.${system}.agenix
        ];
      };

      nixosConfigurations.firefly = nixpkgs.lib.nixosSystem {
        system = "x86_64-linux";
        modules = [
          ./lib/base.nix
          "${nixpkgs}/nixos/modules/virtualisation/lxc-container.nix"
          ./firefly/configuration.nix
          agenix.nixosModules.default
        ];
      };
      nixosConfigurations.anaxa = nixpkgs.lib.nixosSystem {
        system = "x86_64-linux";
        modules = [
          ./lib/base.nix
          "${nixpkgs}/nixos/modules/virtualisation/lxc-container.nix"
          ./anaxa/configuration.nix
          agenix.nixosModules.default
        ];
      };
      nixosConfigurations.akivili = nixpkgs.lib.nixosSystem {
        system = "x86_64-linux";
        modules = [
          ./lib/base.nix
          "${nixpkgs}/nixos/modules/virtualisation/lxc-container.nix"
          ./akivili/configuration.nix
          agenix.nixosModules.default
        ];
      };
      nixosConfigurations.seele = nixpkgs.lib.nixosSystem {
        system = "x86_64-linux";
        modules = [
          ./lib/base.nix
          "${nixpkgs}/nixos/modules/virtualisation/lxc-container.nix"
          ./seele/configuration.nix
          agenix.nixosModules.default
        ];
      };
      nixosConfigurations.jingliu =
        let
          system = "x86_64-linux";
          # pkgs = import nixpkgs { inherit system; };
        in
        nixpkgs.lib.nixosSystem {
          modules = [
            ./jingliu/configuration.nix
            vpn-confinement.nixosModules.default
            agenix.nixosModules.default
            proxmox-nixos.nixosModules.proxmox-ve
            (
              { pkgs, lib, ... }:
              {
                nixpkgs.overlays = [
                  proxmox-nixos.overlays.${system}
                ];
              }
            )
          ];
        };
      nixosConfigurations.herta = nixpkgs.lib.nixosSystem {
        modules = [
          ./herta/configuration.nix
          agenix.nixosModules.default
        ];
      };
      nixosConfigurations.phainon = nixpkgs.lib.nixosSystem {
        system = "x86_64-linux";
        modules = [
          "${nixpkgs}/nixos/modules/virtualisation/lxc-container.nix"
          ./lib/base.nix
          ./phainon/configuration.nix
          agenix.nixosModules.default
          nix-minecraft.nixosModules.minecraft-servers
          { nixpkgs.overlays = [ nix-minecraft.overlay ]; }
        ];
      };
      nixosConfigurations.bronya = nixpkgs.lib.nixosSystem {
        system = "x86_64-linux";
        modules = [
          "${nixpkgs}/nixos/modules/virtualisation/lxc-container.nix"
          ./bronya/configuration.nix
          agenix.nixosModules.default
        ];
      };
    };
}
