# Container image for the `build_image` just recipe, built by nix instead of
# pulled from a registry: no Dockerfile, no network, and the squashfs tools
# come from the same nixpkgs pin as the rest of the repo. dockerTools
# .buildLayeredImage places the full closure of `contents` under /nix/store
# inside the image (includeStorePaths defaults to true), so the dynamically
# linked mksquashfs/unsquashfs find their interpreters, while the merged
# /bin tree from the buildEnv below sits at the image root for plain `sh -c`
# use. The localhost/ prefix keeps `podman load` from rewriting the name, so
# the recipe can find the cached image with
# `podman image exists localhost/lxc-build:latest`.
{ pkgs }:

# Everything the recipe needs inside the container, merged into a single
# closure: a shell (bash provides /bin/sh), coreutils for
# mkdir/install/rm/chmod, and Nix's squashfs-tools (unsquashfs + mksquashfs,
# xz support linked in via liblzma). buildEnv's default pathsToLink [ "/" ]
# links each package's full output tree, so /bin/sh, /bin/mksquashfs etc. all
# land in the merged root.
let
  env = pkgs.buildEnv {
    name = "lxc-build-env";

    paths = with pkgs; [
      bash
      coreutils
      squashfsTools
    ];
  };
in
pkgs.dockerTools.buildLayeredImage {
  name = "localhost/lxc-build";
  tag = "latest";

  contents = [ env ];

  # Pre-create the mount point the recipe bind-mounts ./build/<host> into.
  extraCommands = ''
    mkdir -p work
  '';

  config = {
    WorkingDir = "/work";
    Cmd = [ "/bin/sh" ];
  };
}
