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

# Update every machine defined in this flake: hosts are derived from
# nixosConfigurations at runtime, each classified by
# `nix eval .#nixosConfigurations.<host>.config.boot.isContainer --json`
# (--raw cannot print booleans); the lxc-container module sets
# boot.isContainer = true, so LXC containers go to `just build_image <host>`
# and everything else to `just deploy <host>`. A failing host does not stop
# the others; this recipe exits non-zero if any host failed.
# Pass host names to update only those. just recipe parameters are
# positional (no key=value named arguments in this just version), so the
# dry run is a flag instead:
# Usage: just update-all [--dry] [HOST ...] — --dry prints the plan only
[arg("dry", long, value="true", help="print the planned action per host; execute nothing")]
update-all dry="false" *HOSTS:
    #!/usr/bin/env bash
    set -uo pipefail

    err() { printf '\033[1;31merror:\033[0m %s\n' "$*" >&2; }
    log() { printf '\033[1;34m==>\033[0m %s\n' "$*"; }

    # just passes the --dry flag as "true"; the parameter default is "false".
    DRY=0
    if [[ "{{ dry }}" == "true" ]]; then
        DRY=1
    fi

    # Optional host filter: only the named hosts are processed.
    FILTERED=()
    read -r -a FILTERED <<< "{{ HOSTS }}"

    # Derive the host list dynamically from the flake (never hardcoded).
    log "Listing nixosConfigurations from the flake..."
    ALL_HOSTS=()
    read -r -a ALL_HOSTS <<< "$(nix eval .#nixosConfigurations \
        --apply 'ps: builtins.concatStringsSep " " (builtins.attrNames ps)' --raw)"
    if [[ ${#ALL_HOSTS[@]} -eq 0 ]]; then
        err "flake defines no nixosConfigurations"
        exit 1
    fi

    if [[ ${#FILTERED[@]} -gt 0 ]]; then
        HOSTS=()
        for h in "${FILTERED[@]}"; do
            known=0
            for a in "${ALL_HOSTS[@]}"; do
                [[ "$a" == "$h" ]] && known=1
            done
            if [[ $known -eq 1 ]]; then
                HOSTS+=("$h")
            else
                err "'$h' is not a nixosConfiguration in this flake"
                exit 2
            fi
        done
    else
        HOSTS=("${ALL_HOSTS[@]}")
    fi

    if (( DRY )); then
        log "DRY RUN: printing the planned action per host; nothing will be executed"
    fi

    SUCCEEDED=()
    FAILED=()
    for host in "${HOSTS[@]}"; do
        log "[$host] classifying: nix eval .#nixosConfigurations.$host.config.boot.isContainer --json"
        if ! is_container="$(nix eval ".#nixosConfigurations.$host.config.boot.isContainer" --json)"; then
            err "[$host] classification failed (eval error above); skipping"
            FAILED+=("$host")
            continue
        fi
        case "$is_container" in
            true)  action=build_image; desc="LXC container (boot.isContainer=true)" ;;
            false) action=deploy;      desc="not an LXC container (boot.isContainer=false)" ;;
            *)
                err "[$host] unexpected boot.isContainer value: $is_container"
                FAILED+=("$host")
                continue
                ;;
        esac

        log "[$host] $desc -> planned action: just $action $host"
        if (( DRY )); then
            log "[$host] dry-run: would run 'just $action $host' (not executing)"
            SUCCEEDED+=("$host")
            continue
        fi

        log "[$host] running: just $action $host"
        if just "$action" "$host"; then
            log "[$host] done"
            SUCCEEDED+=("$host")
        else
            err "[$host] 'just $action $host' FAILED"
            FAILED+=("$host")
        fi
    done

    # Summary; the exit code reports whether anything went wrong.
    log "summary (${#HOSTS[@]} host(s), dry-run=$DRY)"
    for h in "${SUCCEEDED[@]}"; do
        if (( DRY )); then
            log "  planned: $h"
        else
            log "  ok:      $h"
        fi
    done
    if [[ ${#FAILED[@]} -gt 0 ]]; then
        for h in "${FAILED[@]}"; do
            err "  FAILED:  $h"
        done
        err "${#FAILED[@]} of ${#HOSTS[@]} host(s) failed"
        exit 1
    fi
    if (( DRY )); then
        log "dry run complete; no changes were made"
    else
        log "all ${#HOSTS[@]} host(s) updated successfully"
    fi

    if (( DRY )); then
        tofu plan
    else
        tofu apply -y
    fi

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
