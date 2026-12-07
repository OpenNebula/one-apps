variable "VRouter" {
  type = map(map(string))

  default = {
    "x86_64" = {
      iso_url = "export/alpine324.qcow2"
    }

    "aarch64" = {
      iso_url = "export/alpine324.aarch64.qcow2"
    }
  }
}
