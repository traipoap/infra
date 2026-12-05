# SPDX-License-Identifier: Apache-2.0

terraform {
  required_version = ">= 1.5.0"

  required_providers {
    proxmox = {
      source  = "bpg/proxmox"
      version = "0.111.1"
    }
  }
  cloud {
    organization = "traipoap"
    workspaces {
      name = "proxmox"
    }
  }
}
