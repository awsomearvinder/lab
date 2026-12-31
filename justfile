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

    # Join the new container to the wireguard mesh (mandatory: lib/wireguard.nix
    # asserts every host has an entry). Guarded so re-running this recipe on an
    # existing container is a no-op.
    if ! grep -Eq "\"host\"[[:space:]]*:[[:space:]]*\"{{ HOST }}\"" lib/wg_servers.json; then
        just wg-host {{ HOST }}
    fi

# Register a wireguard service on a host:
# - generates a keypair with `wg` (wireguard-tools, from the devshell)
# - appends { service, host, publicKey } to lib/wg_services.json
# - encrypts the private key with agenix for this machine (bender) and the
#   target host, stored at secrets/wireguard/<service>.age
# - registers the secret in secrets/secrets.nix and checks the recipients
# lib/wireguard.nix picks the entry up on the next build of that host and
# brings up a wg-<service> interface with the decrypted private key. Run
# this inside `nix develop` (needs wg + agenix). Service names are capped
# at 12 characters so the wg-<service> interface fits in 15 (IFNAMSIZ).
# Usage: just wg-add <service> <host>
wg-add SERVICE HOST:
    #!/usr/bin/env bash
    set -euo pipefail

    # just parameters arrive via interpolation, not as shell variables.
    SERVICE='{{ SERVICE }}'
    HOST='{{ HOST }}'

    err() { printf '\033[1;31merror:\033[0m %s\n' "$*" >&2; }
    log() { printf '\033[1;34m==>\033[0m %s\n' "$*"; }

    if [[ ${#SERVICE} -gt 12 ]]; then
        err "'$SERVICE' is too long: the wg-$SERVICE interface must fit in 15 characters"
        exit 1
    fi
    if grep -Eq "\"service\"[[:space:]]*:[[:space:]]*\"$SERVICE\"" lib/wg_services.json; then
        err "'$SERVICE' is already registered in lib/wg_services.json"
        exit 1
    fi

    # Recipients for the private key, both read from secrets/secrets.nix:
    # this machine (so the key stays manageable from here) and the target
    # host (so its agenix module can decrypt the key at activation).
    BENDER_KEY=$(grep -E '^  bender = ' secrets/secrets.nix | grep -oE 'ssh-[A-Za-z0-9+/=]+')
    HOST_KEY=$(grep -E "^  ${HOST} = " secrets/secrets.nix | grep -oE 'ssh-[A-Za-z0-9+/=]+' || true)
    if [[ -z "$HOST_KEY" ]]; then
        err "'$HOST' has no key in secrets/secrets.nix; add the host first (e.g. 'just add_incus_container $HOST')"
        exit 1
    fi

    # Generate the keypair.
    log "generating wireguard keypair for $SERVICE on $HOST"
    WG_PRIVATE=$(wg genkey)
    WG_PUBLIC=$(printf '%s' "$WG_PRIVATE" | wg pubkey)

    ADDRESS=$(WG_FILE="$PWD/lib/wg_services.json" nix eval --impure --raw --expr '
        let
            raw = builtins.fromJSON (builtins.readFile (builtins.getEnv "WG_FILE"));
            servers = if builtins.typeOf raw == "list" then raw else [ ];
            # NB: no builtins.foldl in here; its apostrophe would end the
            # single-quoted shell string. Sort and take the last octet.
            sorted = builtins.sort (a: b: a < b) (map (e: builtins.floor (e.address / 1)) servers);
        in toString (if sorted == [ ] then 1 else builtins.elemAt sorted (builtins.length sorted - 1) + 1)
    ')
    PORT=$(WG_FILE="$PWD/lib/wg_services.json" nix eval --impure --raw --expr '
        let
            raw = builtins.fromJSON (builtins.readFile (builtins.getEnv "WG_FILE"));
            servers = if builtins.typeOf raw == "list" then raw else [ ];
            # NB: no builtins.foldl in here; its apostrophe would end the
            # single-quoted shell string. Sort and take the last octet.
            sorted = builtins.sort (a: b: a < b) (map (e: builtins.floor (e.port / 1)) servers);
        in toString ((if sorted == [ ] then 1 else builtins.elemAt sorted (builtins.length sorted - 1)) + 51820)
    ')
    log "assigned 10.130.1.$ADDRESS/32 to $HOST"

    # Register the public key in lib/wg_services.json. jq isn't in the
    # devshell, so the JSON list is edited with nix itself; --impure lets the
    # expression read the values from the environment.
    WG_SERVICE="$SERVICE" WG_HOST="$HOST" WG_PUBLIC="$WG_PUBLIC" WG_ADDRESS="$ADDRESS" WG_PORT="$PORT" WG_FILE="$PWD/lib/wg_services.json" \
        nix eval --impure --raw --expr '
            let
                raw = builtins.fromJSON (builtins.readFile (builtins.getEnv "WG_FILE"));
                services = if builtins.typeOf raw == "list" then raw else [ ];
                entry = {
                    service = builtins.getEnv "WG_SERVICE";
                    host = builtins.getEnv "WG_HOST";
                    publicKey = builtins.getEnv "WG_PUBLIC";
                    address = builtins.fromJSON (builtins.getEnv "WG_ADDRESS");
                    port = builtins.fromJSON (builtins.getEnv "WG_PORT");
                };
            in builtins.toJSON (services ++ [ entry ])
        ' > lib/wg_services.json.tmp
    # pretty-print (python3 is in the devshell; jq isn't)
    python3 -m json.tool lib/wg_services.json.tmp > lib/wg_services.json
    rm lib/wg_services.json.tmp
    log "registered $SERVICE in lib/wg_services.json"

    # Register the secret so agenix knows its recipients. No full `agenix -r`
    # rekey is needed: -e below encrypts directly with the current keys, and
    # a rekey would needlessly rewrite every other .age file.
    if ! grep -q "\"wireguard/$SERVICE.age\"" secrets/secrets.nix; then
        awk -i inplace -v service="$SERVICE" -v host="$HOST" '
            /^}$/ && !inserted {
                printf "  \"wireguard/%s.age\".publicKeys = [\n    bender\n    %s\n  ];\n", service, host
                inserted = 1
            }
            { print }
        ' secrets/secrets.nix
        log "registered wireguard/$SERVICE.age in secrets/secrets.nix"
    fi

    # Encrypt the private key for the recipients in secrets/secrets.nix.
    # Piped stdin replaces the secret (agenix >= 0.15), so no editor needed.
    # agenix resolves FILE relative to the rules file's directory, hence the
    # wireguard/ prefix instead of secrets/wireguard/.
    mkdir -p secrets/wireguard
    AGENIX_RULES=secrets/secrets.nix agenix -e "wireguard/$SERVICE.age" <<<"$WG_PRIVATE"
    log "encrypted the private key to secrets/wireguard/$SERVICE.age"

    # Sanity check: every secret's recipients match secrets/secrets.nix.
    AGENIX_RULES=secrets/secrets.nix agenix -c

    log "done. Rebuild $HOST (just deploy $HOST, or just build_image $HOST for LXC) to bring up wg-$SERVICE"

# Register a host in the wireguard mesh:
# - generates a keypair with `wg` (wireguard-tools, from the devshell)
# - assigns the next free /32 on 10.130.0.0/24 and appends
#   { host, publicKey, address } to lib/wg_servers.json
# - encrypts the private key with agenix for this machine (bender) and the
#   host, stored at secrets/wireguard/<host>.age
# - registers the secret in secrets/secrets.nix and checks the recipients
# lib/wireguard.nix picks the entry up on the next build: the host gets a wg0
# interface peering with every other registered host over its ddns hostname.
# Every host must be registered (the mesh is mandatory); `add_incus_container`
# runs this for new containers automatically. Run inside `nix develop`
# (needs wg + agenix).
# Usage: just wg-host <host>
wg-host HOST:
    #!/usr/bin/env bash
    set -euo pipefail

    # just parameters arrive via interpolation, not as shell variables.
    HOST='{{ HOST }}'

    err() { printf '\033[1;31merror:\033[0m %s\n' "$*" >&2; }
    log() { printf '\033[1;34m==>\033[0m %s\n' "$*"; }

    if grep -Eq "\"host\"[[:space:]]*:[[:space:]]*\"$HOST\"" lib/wg_servers.json; then
        err "'$HOST' is already registered in lib/wg_servers.json"
        exit 1
    fi
    if [[ ! -d "$HOST" ]]; then
        err "'$HOST' has no host directory in this repository"
        exit 1
    fi

    # Recipients for the private key, both read from secrets/secrets.nix:
    # this machine (so the key stays manageable from here) and the host (so
    # its agenix module can decrypt the key at activation).
    BENDER_KEY=$(grep -E '^  bender = ' secrets/secrets.nix | grep -oE 'ssh-[A-Za-z0-9+/=]+')
    HOST_KEY=$(grep -E "^  ${HOST} = " secrets/secrets.nix | grep -oE 'ssh-[A-Za-z0-9+/=]+' || true)
    if [[ -z "$HOST_KEY" ]]; then
        err "'$HOST' has no key in secrets/secrets.nix; add the host first (e.g. 'just add_incus_container $HOST')"
        exit 1
    fi

    # Generate the keypair.
    log "generating wireguard keypair for $HOST"
    WG_PRIVATE=$(wg genkey)
    WG_PUBLIC=$(printf '%s' "$WG_PRIVATE" | wg pubkey)

    # Assign the next free address on the mesh subnet (10.130.0.0/24): the
    # highest octet already in use, plus one. jq isn't in the devshell, so
    # the JSON list is edited with nix itself; --impure lets the expression
    # read the values from the environment.
    ADDRESS=$(WG_FILE="$PWD/lib/wg_servers.json" nix eval --impure --raw --expr '
        let
            raw = builtins.fromJSON (builtins.readFile (builtins.getEnv "WG_FILE"));
            servers = if builtins.typeOf raw == "list" then raw else [ ];
            # NB: no builtins.foldl in here; its apostrophe would end the
            # single-quoted shell string. Sort and take the last octet.
            sorted = builtins.sort (a: b: a < b) (map (e: builtins.floor (e.address / 1)) servers);
        in toString (if sorted == [ ] then 1 else builtins.elemAt sorted (builtins.length sorted - 1) + 1)
    ')
    log "assigned 10.130.0.$ADDRESS/32 to $HOST"

    WG_HOST="$HOST" WG_PUBLIC="$WG_PUBLIC" WG_ADDRESS="$ADDRESS" WG_FILE="$PWD/lib/wg_servers.json" \
        nix eval --impure --raw --expr '
            let
                raw = builtins.fromJSON (builtins.readFile (builtins.getEnv "WG_FILE"));
                servers = if builtins.typeOf raw == "list" then raw else [ ];
                entry = {
                    host = builtins.getEnv "WG_HOST";
                    publicKey = builtins.getEnv "WG_PUBLIC";
                    # WG_ADDRESS arrives as a string; fromJSON turns it into a number.
                    address = builtins.fromJSON (builtins.getEnv "WG_ADDRESS");
                };
            in builtins.toJSON (servers ++ [ entry ])
        ' > lib/wg_servers.json.tmp
    # pretty-print (python3 is in the devshell; jq isn't)
    python3 -m json.tool lib/wg_servers.json.tmp > lib/wg_servers.json
    rm lib/wg_servers.json.tmp
    log "registered $HOST in lib/wg_servers.json"

    # Register the secret so agenix knows its recipients. No full `agenix -r`
    # rekey is needed: -e below encrypts directly with the current keys, and
    # a rekey would needlessly rewrite every other .age file.
    if ! grep -q "\"wireguard/$HOST.age\"" secrets/secrets.nix; then
        awk -i inplace -v host="$HOST" '
            /^}$/ && !inserted {
                printf "  \"wireguard/%s.age\".publicKeys = [\n    bender\n    %s\n  ];\n", host, host
                inserted = 1
            }
            { print }
        ' secrets/secrets.nix
        log "registered wireguard/$HOST.age in secrets/secrets.nix"
    fi

    # Encrypt the private key for the recipients in secrets/secrets.nix.
    # Piped stdin replaces the secret (agenix >= 0.15), so no editor needed.
    # agenix resolves FILE relative to the rules file's directory, hence the
    # wireguard/ prefix instead of secrets/wireguard/.
    mkdir -p secrets/wireguard
    AGENIX_RULES=secrets/secrets.nix agenix -e "wireguard/$HOST.age" <<<"$WG_PRIVATE"
    log "encrypted the private key to secrets/wireguard/$HOST.age"

    # Sanity check: every secret's recipients match secrets/secrets.nix.
    AGENIX_RULES=secrets/secrets.nix agenix -c

    log "done. Rebuild $HOST (just deploy $HOST, or just build_image $HOST for LXC) to bring up wg0"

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
    attrs=$(nix eval --raw .#packages.x86_64-linux \
        --apply 'ps: builtins.concatStringsSep "\n" (
            builtins.filter (a: builtins.hasAttr "version" ps.${a}) (builtins.attrNames ps)
        )')
    if [[ -n "$attrs" ]]; then
        while IFS= read -r attr; do
            echo ">> $attr"
            nix run nixpkgs#nix-update -- "$attr" --flake
        done <<< "$attrs"
    fi
