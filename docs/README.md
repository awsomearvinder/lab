So, a couple of my friends have wanted to know how my rhude goldberg machine works.
Here's my attempt at an explanation.

Most all of my homelab is NixOS based. I have a few snippets of terraform, a bit of bash
and there's a few manual steps that have to be done to set it up sadly. With that said,
I'll try to explain everything in terms of the hosts.

# Jingliu
This host is the router for my network. My network is based off of omada APs, and it
has a few key things it runs:

- DNS, from adguard home
- The Omada Controller
- DHCP
- DHv6-PD, so it can get prefixes down for each of it's interfaces.

Currently, it also routes back a static prefix on IPv4 land to herta, so we don't need
to double NAT for herta's containers and VM's. Routing back IPv6 currently is
an unsolved problem. I don't have a really great solution for it as we'd need to
subdelegate an IPv6 prefix from DHCPv6-PD from systemd-networkd down to `herta`,
but currently it seems like that's not a capability `systemd-networkd` supports.
A jank work around in the future might be to give herta a second NIC, put that on
a vlan, and let `systemd-networkd` manage that vlan with it's own `/64`. The containers
could then grab an IPv6 address from `jingliu`'s RA. A bridge network on the herta side
might work for this? But we might have to resort to a macvlan anyways, and it might
make more sense as Incus doesn't really have control over the network in that case
anyways.


# Herta
This host is my physical server. It runs `incus` for it's hypervisor, and provides
SSO through `pocket-id` and `lldap`. There's a bit of manual config needed here
to setup the admin account, as well as connect incus to the oidc provider.

It also runs the central logging stack: `Loki` for log storage and `Grafana`
for querying and dashboards, served at `https://grafana.herta.arvinderd.com`
through caddy. Both are configured by `lib/logging.nix` under the
`custom.logging` options.

# Logging
Every host (and incus container) imports `lib/base.nix`, which imports
`lib/logging.nix`. By default each host runs an `alloy` client that tails its
own journald and pushes to Loki on herta at
`http://loki.herta.arvinderd.com:3100` — the ddns wildcard record makes that
hostname resolve everywhere, so no DNS changes are needed. The client can be turned off per host with
`custom.logging.client.enable = false`, and the push target overridden with
`custom.logging.client.pushUrl`.

The server side is enabled only on herta (`custom.logging.server.enable =
true`). It stores logs on disk with a 30 day retention (`custom.logging.server.retention`),
and Grafana gets its admin password and secret key from agenix
(`secrets/grafana_admin_password.age` and `secrets/grafana_secret_key.age`,
encrypted to bender and herta). If you add a new host key that needs to read
those secrets, rekey with `agenix --rekey`.
# Firefly
This container runs Home Assistant (behind Caddy at `home.firefly.arvinderd.com`)
and can authenticate users via SSO against the `pocket-id` instance on herta.
See [firefly.md](./firefly.md) for the setup details.

# Incus containers / VMs
These are configured through NixOS. You just import
`${nixpkgs}/nixos/moduels/virtualisation/lxc-container.nix`, and as a result you can
now build an image. For example:

```nix
nixosConfigurations.container = nixpkgs.lib.nixosSystem {
  system = "x86_64-linux";
  modules = [
    "${nixpkgs}/nixos/modules/virtualisation/lxc-container.nix"
  ];
}
```
combined with:
```bash
nix build .#nixosConfigurations.container.config.system.build.squashfs
nix build .#nixosConfigurations.container.config.system.build.metadata
```
gives you both the metadata and squashfs needed for an LXC container.

Terraform can then push out this image if configured as:
```hcl
resource "incus_image" "container" {
  source_file = {
    # not sure these paths are correct, they're the `.squashfs` and `.tar.xz` in `result/` after
    # the nix build.
    data_path = "${path.root}/result/nixos-lxc-image-x86_64-linux.squashfs"
    metadata_path = "${path.root}/result/nixos-lxc-image-foo.tar.xz"
  }
  # So we rebuild the image when the file above changes.
  lifecycle {
    replace_triggered_by = [
      terraform_data.nixos_image
    ]
  }
}
resource "terraform_data" "image" {
  input = filemd5("${path.root}/result/nixos-lxc-image-x86_64-linux.squashfs")
}
```

Terraform will also automatically replace instances that rely on this image
for you.

The building of the image for this repository is automated by the `justfile`,
so you can just do `just build_image $HOST`, followed by `tofu apply`.

The `justfile` also modifies the image to put the SSH key for the host into
the image, which is useful as we use `agenix` to manage secrets. As a result
`agenix` can use the host SSH keys to decrypt the secrets, and the nix services
that reference them can then read them.

# Other tidbits and moving parts.

You probably want your host to automatically setup DNS. For that, we turn off privacy
addresses for IPv6 and push out addresses to porkbun. This uses oink, and is automatically
configured by `lib/ddns.nix`. In order for it to work, make sure the host can decrypt
the oink secrets in the `secrets/` folder, by modifying `secrets.nix`. You'll also
have to run `nix run github:ryantm/agenix -- -r` after to rekey the files.

# Keeping dependencies up to date.

There are two kinds of pinned dependencies here, and each has its own automation.

## Flake inputs (`flake.lock`)

The flake inputs (nixpkgs, agenix, proxmox-nixos, ...) are bumped weekly by
`.github/workflows/flake-bump.yaml`, which runs `nix flake update` and opens a PR
against the resulting `flake.lock` change. 

## Pinned derivations (e.g. firefly's `hass-oidc-auth`)

Some things aren't flake inputs — they're inline `pkgs.fetchFromGitHub` pins inside
configurations, like the OIDC auth component for Home Assistant on firefly. These are
bumped by `.github/workflows/derivation-bump.yaml`, which uses
[nix-update](https://github.com/Mic92/nix-update): it checks each package's upstream
for a newer stable release and, when there is one, rewrites the `rev` and recomputes
the fixed hash before opening a PR.

To opt a derivation in, three small things:

1. Put the derivation in its own file under `pkgs/` (e.g. `pkgs/hass-oidc-auth.nix`).
   This keeps it importable from configurations *and* nix-update's per-file
   search-and-replace safe — it does naive text substitution, so files with multiple
   packages can confuse it.
2. Import it wherever you need it, e.g. `firefly/configuration.nix`:

   ```nix
   hassOidcAuth = import ../pkgs/hass-oidc-auth.nix { inherit pkgs; };
   ```

3. Expose it under the flake's `packages` output — that attribute set is exactly the
   list the bump workflow iterates over:

   ```nix
   packages.${system} = {
     hass-oidc-auth = import ./pkgs/hass-oidc-auth.nix { inherit pkgs; };
   };
   ```

To run the bump manually, instead of waiting for the weekly schedule:

```bash
just update-derivations
```

It loops over everything under `packages`, runs `nix-update --flake` on each, and
leaves the changes in your working tree so you can review with `git diff` before
committing or opening a PR. Derivations pinned to a specific commit (rather than a
version tag) are skipped by nix-update's release detection — bump those by hand.

A note on reviews: CI currently only builds jingliu, so an automated bump PR won't be
validated for other hosts. The diff is usually two lines (`rev` + `hash`), and the
changelog of the upstream release tells you whether anything behavioural changed.
