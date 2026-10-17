resource "incus_image" "firefly" {
  source_file = {
    data_path = "${path.root}/build/nixos-lxc-image-x86_64-linux.firefly-build.squashfs"
    metadata_path = "${path.root}/build/nixos-container-img.firefly.metadata.tar.xz"
  }

  lifecycle {
    replace_triggered_by = [
      terraform_data.firefly
    ]
  }
}

resource "terraform_data" "firefly" {
  input = filemd5("${path.root}/build/nixos-lxc-image-x86_64-linux.firefly-build.squashfs")
}

resource "incus_storage_volume" "firefly_data" {
  name = "firefly_data"
  pool = incus_storage_pool.default.name
}

resource "incus_instance" "firefly" {
  name = "firefly"
  image = incus_image.firefly.fingerprint
  profiles = [incus_profile.default.name]
  device {
    name = "firefly_data"
    type = "disk"
    properties = {
      path = "/data"
      source = incus_storage_volume.firefly_data.name
      pool = incus_storage_pool.default.name
    }
  }
  device {
    name = "firefly"
    type = "disk"
    properties = {
      path = "/"
      pool = incus_storage_pool.default.name
    }
  }
}
