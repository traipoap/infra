# SPDX-License-Identifier: Apache-2.0

terraform {
  required_version = ">= 1.5.0"

  required_providers {
    proxmox = {
      source  = "bpg/proxmox"
      version = "0.125.2"
    }
  }
  # cloud {
  #   organization = "traipoap"
  #   workspaces {
  #     name = "proxmox"
  #   }
  # }
  backend "local" {
    path = "terraform.tfstate"
  }
}
