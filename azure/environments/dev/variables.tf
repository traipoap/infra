variable "resource_group_name" {
  type        = string
  description = "Resource group hosting the network stack"
  default     = "microservices-rg"
}

variable "location" {
  type        = string
  description = "Azure region — Southeast Asia (Singapore) matches the GCP asia-southeast1 / AWS ap-southeast-7 plan"
  default     = "southeastasia"
}

variable "vnet_name" {
  type        = string
  description = "Virtual network name"
  default     = "microservices-vnet"
}

variable "address_space" {
  type        = list(string)
  description = "VNet address space — supernet shared by all three clouds"
  default     = ["172.16.0.0/16"]
}

variable "subnets" {
  type = list(object({
    name   = string
    prefix = string
    zone   = string
  }))
  description = "Subnets mapped 1:1 to Availability Zones for k8s HA zone spread. Azure subnets are regional — `zone` is documentation only; VMs pin their zone at creation (azurerm_linux_virtual_machine `zone`). Default splits the 172.16.2.0/24 slice (AWS .0, GCP .1, Azure .2) into 3 × /26; 172.16.2.192/26 stays spare."
  default = [
    { name = "microservices-subnet-az1", prefix = "172.16.2.0/26", zone = "1" },
    { name = "microservices-subnet-az2", prefix = "172.16.2.64/26", zone = "2" },
    { name = "microservices-subnet-az3", prefix = "172.16.2.128/26", zone = "3" },
  ]

  validation {
    condition     = length(distinct([for s in var.subnets : s.name])) == length(var.subnets)
    error_message = "Subnet names must be unique — duplicate names are silently dropped by for_each."
  }

  validation {
    condition     = alltrue([for s in var.subnets : can(cidrhost(s.prefix, 0))])
    error_message = "Each subnet prefix must be a valid CIDR."
  }
}

variable "nsg_name" {
  type        = string
  description = "Network security group name (security group + subnet-level ACL role)"
  default     = "microservices-nsg"
}
