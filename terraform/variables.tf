# Networking
variable "network_bridge" {
  type    = string
  default = "vmbr0"
}

variable "cluster_subnet" {
  type    = string
  default = "192.168.1.0/24"
}

variable "gateway_ip" {
  type    = string
  default = "192.168.1.1"
}

variable "dns_servers" {
  type    = list(string)
  default = ["8.8.8.8", "8.8.4.4"]
}

# Provider/Agent
variable "proxmox_endpoint" {
  type    = string
  default = "https://proxmox.example.com"
}

variable "proxmox_username" {
  type    = string
  default = "example@pam"
}

variable "proxmox_ssh_username" {
  type    = string
  default = "example"
}

variable "proxmox_password" {
  type        = string
  description = "Another way create a variable password into secrets.auto.tfvars file following reference https://developer.hashicorp.com/terraform/language/values/variables"
  sensitive   = true
}

# cloud_configs
variable "datastore_id" {
  type    = string
  default = "local"
}

variable "timezone" {
  type    = string
  default = "Asia/Bangkok"
}

variable "ssh_username" {
  type    = string
  default = "example"
}

variable "ssh_public_keys" {
  type        = list(string)
  description = "Another way create list of SSH public keys into secrets.auto.tfvars file"
  default     = []
}

# Resource of main
variable "ansible_inventory_path" {
  type    = string
  default = "../ansible/inventory/hosts"
}

variable "ansible_haproxy_path" {
  type    = string
  default = "../ansible/roles/load-balance/templates/haproxy.cfg.j2"
}

# --- Dynamic node scaling ---
# Each role maps to a LIST of VM specs: one entry = one VM.
# Add/remove entries to scale a role, and set node_name per entry to
# spread VMs across PVE nodes. (A map can only hold ONE value per key —
# writing the same key twice silently drops all but the last entry.)
variable "cluster_node_specs" {
  type = map(list(object({
    node_name   = string
    vm_id       = number
    name        = string
    cpu_cores   = number
    ram_mb      = number
    ip          = number
    clone_vm_id = number
    disks = list(object({
      datastore_id = string
      interface    = string
      size         = number
    }))
  })))

  # Fail fast on config mistakes that would otherwise silently corrupt the
  # cluster: duplicate names get dropped by merge() in locals.tf, duplicate
  # vm_ids/IPs make PVE reject the clone or collide on the network.
  validation {
    condition = (
      length(distinct(flatten([for _, entries in var.cluster_node_specs : [for e in entries : e.name]])))
      == length(flatten([for _, entries in var.cluster_node_specs : [for e in entries : e.name]]))
      &&
      length(distinct(flatten([for _, entries in var.cluster_node_specs : [for e in entries : e.vm_id]])))
      == length(flatten([for _, entries in var.cluster_node_specs : [for e in entries : e.vm_id]]))
      &&
      length(distinct(flatten([for _, entries in var.cluster_node_specs : [for e in entries : e.ip]])))
      == length(flatten([for _, entries in var.cluster_node_specs : [for e in entries : e.ip]]))
      &&
      alltrue([for _, entries in var.cluster_node_specs : alltrue([for e in entries : length(e.disks) > 0])])
    )
    error_message = "cluster_node_specs: VM names, vm_ids and ip offsets must be unique across ALL roles, and every entry must declare at least one disk."
  }

  default = {
    super = [
      {
        node_name   = "proxmox-04"
        vm_id       = 111
        name        = "edge"
        clone_vm_id = 9500
        cpu_cores   = 2
        ram_mb      = 4098
        ip          = 9
        disks = [
          { datastore_id = "local", interface = "scsi0", size = 32 }
        ]
      },
      {
        node_name   = "proxmox-04"
        vm_id       = 112
        name        = "hardening"
        clone_vm_id = 9500
        cpu_cores   = 2
        ram_mb      = 4098
        ip          = 10
        disks = [
          { datastore_id = "local", interface = "scsi0", size = 32 }
        ]
      }
    ]
    master = [
      {
        node_name   = "proxmox-02"
        vm_id       = 211
        name        = "controlplan-1"
        clone_vm_id = 9400
        cpu_cores   = 2
        ram_mb      = 4098
        ip          = 11
        disks = [
          { datastore_id = "local", interface = "scsi0", size = 32 }
        ]
      },
      {
        node_name   = "proxmox-03"
        vm_id       = 212
        name        = "controlplan-2"
        clone_vm_id = 9300
        cpu_cores   = 2
        ram_mb      = 4098
        ip          = 12
        disks = [
          { datastore_id = "local", interface = "scsi0", size = 32 }
        ]
      },
      {
        node_name   = "proxmox-01"
        vm_id       = 213
        name        = "controlplan-3"
        clone_vm_id = 9100
        cpu_cores   = 2
        ram_mb      = 4098
        ip          = 13
        disks = [
          { datastore_id = "worker", interface = "scsi0", size = 32 }
        ]
      }
    ]

    worker = [
      {
        node_name   = "proxmox-01"
        vm_id       = 221
        name        = "worker-1"
        clone_vm_id = 9100
        cpu_cores   = 2
        ram_mb      = 8192
        ip          = 21
        disks = [
          { datastore_id = "worker", interface = "scsi0", size = 32 }
        ]
      },
      {
        node_name   = "proxmox-03"
        vm_id       = 222
        name        = "worker-2"
        clone_vm_id = 9300
        cpu_cores   = 2
        ram_mb      = 8192
        ip          = 22
        disks = [
          { datastore_id = "local", interface = "scsi0", size = 32 }
        ]
      },
      {
        node_name   = "proxmox-02"
        vm_id       = 223
        name        = "worker-3"
        clone_vm_id = 9400
        cpu_cores   = 2
        ram_mb      = 8192
        ip          = 23
        disks = [
          { datastore_id = "local", interface = "scsi0", size = 32 }
        ]
      }
    ]
  }
}
