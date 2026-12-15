default:
    just --list

deploy HOST:
    nixos-rebuild switch --flake .#{{ HOST }} --target-host root@{{ HOST }}.arvinderd.com

add_incus_container HOST:
    #!/usr/bin/env bash

    # Generate keys
    ssh-keygen -t ed25519 -f "./build/{{ HOST }}-ed25519" -q -N ""
    HOST_KEY=$(cat "./build/{{ HOST }}-ed25519")
    HOST_KEY_PUB=$(cat "./build/{{ HOST }}-ed25519.pub")
    trap "cd {{ justfile_directory() }} && rm ./build/{{ HOST }}-ed25519{,.pub}" EXIT

    # Add keys if they don't exist.
    [[ -z "$(dotenvx get {{ uppercase(HOST) }}_SSH_KEY)" ]] && \
      dotenvx set {{ uppercase(HOST) }}_SSH_KEY -- "$HOST_KEY" && \
      dotenvx set {{ uppercase(HOST) }}_SSH_KEY_PUB "$HOST_KEY_PUB" --plain

    HOST_KEY="$(dotenvx get {{ uppercase(HOST)}}_SSH_KEY)"
    HOST_KEY_PUB="$(dotenvx get {{ uppercase(HOST)}}_SSH_KEY_PUB)"

    # Create terraform.
    [ -f "./tf/herta/incus/{{ HOST }}.tf" ] || \
    cat <<EOM > tf/herta/incus/{{ HOST }}.tf
    resource "incus_image" "{{ HOST }}" {
      source_file = {
        data_path = "\${path.root}/build/nixos-lxc-image-x86_64-linux.{{ HOST }}-build.squashfs"
        metadata_path = "\${path.root}/build/nixos-container-img.{{ HOST }}.metadata.tar.xz"
      }

      lifecycle {
        replace_triggered_by = [
          terraform_data.{{ HOST }}
        ]
      }
    }
    resource "terraform_data" "{{ HOST }}" {
      input = filemd5("\${path.root}/build/nixos-lxc-image-x86_64-linux.{{ HOST }}-build.squashfs")
    }

    resource "incus_instance" "{{ HOST }}" {
      name = "{{ HOST }}"
      image = incus_image.{{ HOST }}.fingerprint
      profiles = [incus_profile.default.name]
      device {
        name = "{{ HOST }}"
        type = "disk"
        properties = {
          path = "/"
          pool = incus_storage_pool.default.name
        }
      }
    }
    EOM

    # modify nix files.
    [ -d "./{{ HOST }}" ] || mkdir "{{ HOST }}"
    [ -f "./{{ HOST }}/configuration.nix" ] || echo " { ... }: {}" > "./{{ HOST }}/configuration.nix"

    if ! grep -q "nixosConfigurations.{{ HOST }}" ./flake.nix; then
        awk -i inplace '
            /.*nixosConfigurations.*/ {
                if (count == 0) {
                    print "      nixosConfigurations.{{ HOST }} = nixpkgs.lib.nixosSystem {"
                    print "        system = \"x86_64-linux\";"
                    print "        modules = ["
                    print "          ./lib/base.nix"
                    print "          \"${nixpkgs}/nixos/modules/virtualisation/lxc-container.nix\""
                    print "          ./{{ HOST }}/configuration.nix"
                    print "          agenix.nixosModules.default"
                    print "        ];"
                    print "      };"
                    count++
                }
            }
            { print }
        ' ./flake.nix
    fi

    # add to secrets.nix so ddns works ootb.
    cd secrets/
    if ! grep -q "{{ HOST }}" ./secrets.nix; then
        awk -i inplace '/^in$/ {
            if (count == 0) {
                print "  {{ HOST }} = \"'"$HOST_KEY_PUB"'\";";
                count++
            }
        } 1' ./secrets.nix
        awk -i inplace '/oink.*.age/ {
            print;
            print "    {{ HOST }}";
            next;
        } 1' ./secrets.nix
        agenix -r
    fi

build_image HOST:
    #!/usr/bin/env bash
    set -euo pipefail

    mkdir -p build
    img=$(nix build .#nixosConfigurations.{{ HOST }}.config.system.build.squashfs --print-out-paths)
    metadata=$(nix build .#nixosConfigurations.{{ HOST }}.config.system.build.metadata --print-out-paths)
    SSH_KEY=$(dotenvx get {{ uppercase(HOST) }}_SSH_KEY)
    SSH_KEY_PUB=$(dotenvx get {{ uppercase(HOST) }}_SSH_KEY_PUB)

    # Remove leftovers first: files from older root-owned (sudo) builds can't
    # be overwritten by an unprivileged cp, but rm works since we own build/.
    rm -f "build/nixos-lxc-image-x86_64-linux.{{ HOST }}.squashfs" \
          "build/nixos-container-img.{{ HOST }}.metadata.tar.xz" \
          "build/nixos-lxc-image-x86_64-linux.{{ HOST }}-build.squashfs"
    cp "$img/nixos-lxc-image-x86_64-linux.squashfs" ./build/nixos-lxc-image-x86_64-linux.{{ HOST }}.squashfs
    cp "$metadata/tarball/"*.xz build/nixos-container-img.{{ HOST }}.metadata.tar.xz

    workdir="$PWD/build/tmp/{{ HOST }}"
    rm -rf "$workdir"
    mkdir -p "$workdir"
    # Stage the host keys as files so they never show up in the process list.
    printf '%s\n' "$SSH_KEY" > "$workdir/ssh_host_ed25519_key"
    printf '%s\n' "$SSH_KEY_PUB" > "$workdir/ssh_host_ed25519_key.pub"
    chmod 0600 "$workdir/ssh_host_ed25519_key"
    chmod 0644 "$workdir/ssh_host_ed25519_key.pub"
    trap 'rm -rf "$workdir"' EXIT

    mv ./build/nixos-lxc-image-x86_64-linux.{{ HOST }}.squashfs "$workdir/"

    # unsquashfs/mksquashfs need to run as root to preserve the root-owned
    # file tree of the nix image; do that inside a rootless podman container
    # instead of sudo on the host. Inside the container everything maps to
    # uid/gid 0, so the repacked squashfs stays root-owned like nix's own
    # -all-root builds. The image is built by nix (pkgs/lxc-build-image.nix)
    # and cached locally; rebuild and load it when it isn't there yet.
    if ! podman image exists localhost/lxc-build:latest; then
        podman load --input "$(nix build --print-out-paths .#lxc-build-image)"
    fi
    podman run --rm \
        --volume "$workdir:/work" \
        --workdir /work \
        localhost/lxc-build:latest \
        sh -c '
            unsquashfs -f nixos-lxc-image-x86_64-linux.{{ HOST }}.squashfs
            mkdir -p squashfs-root/etc/ssh
            install -m 0600 ssh_host_ed25519_key squashfs-root/etc/ssh/ssh_host_ed25519_key
            install -m 0644 ssh_host_ed25519_key.pub squashfs-root/etc/ssh/ssh_host_ed25519_key.pub
            mksquashfs squashfs-root nixos-lxc-image-x86_64-linux.{{ HOST }}-build.squashfs -comp xz
            rm -rf squashfs-root
        '

    mv "$workdir/nixos-lxc-image-x86_64-linux.{{ HOST }}-build.squashfs" build/

deploy_tf:
    tofu apply

# Manually bump every derivation exposed under flake `packages` to the latest
# upstream release (what .github/workflows/derivation-bump.yaml does weekly).
# Derivations without a `version` attribute (the helper image
# lxc-build-image, which tracks the nixpkgs pin rather than an upstream
# release) are skipped.
update-derivations:
    #!/usr/bin/env bash
    set -euo pipefail
    attrs=$(nix eval .#packages.x86_64-linux \
        --apply 'ps: builtins.concatStringsSep " " (
            builtins.filter (a: builtins.hasAttr "version" ps.${a}) (builtins.attrNames ps)
        )')
    for attr in $attrs; do
        echo ">> $attr"
        nix run nixpkgs#nix-update -- "$attr" --flake \
            || echo "warning: nix-update failed for $attr" >&2
    done
