resource "incus_storage_volume" "anaxa_bookorbit" {
  name = "anaxa_bookorbit"
  pool = incus_storage_pool.default.name
}
resource "incus_storage_volume" "anaxa_grimmory" {
  name = "anaxa_grimmory"
  pool = incus_storage_pool.default.name
}
resource "incus_image" "anaxa" {
  source_file = {
    data_path = "${path.root}/build/nixos-lxc-image-x86_64-linux.anaxa-build.squashfs"
    metadata_path = "${path.root}/build/nixos-container-img.anaxa.metadata.tar.xz"
  }

  lifecycle {
    replace_triggered_by = [
      terraform_data.anaxa
    ]
  }
}
resource "terraform_data" "anaxa" {
  input = filemd5("${path.root}/build/nixos-lxc-image-x86_64-linux.anaxa-build.squashfs")
}

resource "incus_instance" "anaxa" {
  name = "anaxa"
  image = incus_image.anaxa.fingerprint
  profiles = [incus_profile.default.name]
  device {
    name = "anaxa_bookorbit"
    type = "disk"
    properties = {
      source = incus_storage_volume.anaxa_bookorbit.name
      path = "/var/lib/bookorbit"
      pool = incus_storage_pool.default.name
    }
  }
  device {
    name = "anaxa_grimmory"
    type = "disk"
    properties = {
      source = incus_storage_volume.anaxa_grimmory.name
      path = "/var/lib/grimmory"
      pool = incus_storage_pool.default.name
    }
  }
  device {
    name = "anaxa"
    type = "disk"
    properties = {
      path = "/"
      pool = incus_storage_pool.default.name
    }
  }
}
