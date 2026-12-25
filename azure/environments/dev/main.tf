# Azure network stack — mirrors aws/modules/vpc (VNet + subnet + NSG).
#
# Cloud mapping notes:
#   - "Security group" -> azurerm_network_security_group (NSG)
#   - "ACL"            -> Azure has no separate NACL object; the NSG attached
#                         subnet-wide below plays that role (subnet-boundary filtering)
#   - internet egress  -> not modelled here (add Azure Firewall / NAT Gateway when workloads land)
#
# k8s HA / Availability Zones:
#   Azure subnets are REGIONAL — every subnet spans all zones, so there is no
#   per-zone subnet object. The subnets below are the planning convention for
#   zone spread: each maps 1:1 to an Availability Zone (az1/az2/az3) and k8s
#   nodes pin their zone at VM creation (azurerm_linux_virtual_machine `zone`),
#   so control-plane/worker replicas land in different zones — same shape as the
#   on-prem Proxmox cluster (3 CP + 3 worker) and the AWS multi-AZ layout.

resource "azurerm_resource_group" "microservices" {
  name     = var.resource_group_name
  location = var.location
}

resource "azurerm_virtual_network" "microservices" {
  name                = var.vnet_name
  location            = azurerm_resource_group.microservices.location
  resource_group_name = azurerm_resource_group.microservices.name
  address_space       = var.address_space
}

# One subnet per Availability Zone — the 172.16.2.0/24 slice split into 3 × /26
# (59 usable IPs each after Azure's 5 reserved addresses; 172.16.2.192/26 left
# spare for growth).
resource "azurerm_subnet" "microservices" {
  for_each = { for s in var.subnets : s.name => s }

  name                 = each.value.name
  resource_group_name  = azurerm_resource_group.microservices.name
  virtual_network_name = azurerm_virtual_network.microservices.name
  address_prefixes     = [each.value.prefix]
}

# Mirror of the AWS security group + NACL: everything inside the VNet may talk
# to everything and outbound is unrestricted; the NSG is attached at subnet
# level so it also filters the subnet boundary (the AWS NACL role — Azure has
# no separate ACL object). One NSG shared by all three zone subnets — the rules
# are identical per zone.
resource "azurerm_network_security_group" "microservices" {
  name                = var.nsg_name
  location            = azurerm_resource_group.microservices.location
  resource_group_name = azurerm_resource_group.microservices.name

  security_rule {
    name                       = "allow-vnet-inbound"
    priority                   = 100
    direction                  = "Inbound"
    access                     = "Allow"
    protocol                   = "*"
    source_port_range          = "*"
    source_address_prefix      = "VirtualNetwork"
    destination_port_range     = "*"
    destination_address_prefix = "*"
  }

  security_rule {
    name                       = "allow-all-outbound"
    priority                   = 101
    direction                  = "Outbound"
    access                     = "Allow"
    protocol                   = "*"
    source_port_range          = "*"
    source_address_prefix      = "*"
    destination_port_range     = "*"
    destination_address_prefix = "*"
  }
}

resource "azurerm_subnet_network_security_group_association" "microservices" {
  for_each = azurerm_subnet.microservices

  subnet_id                 = each.value.id
  network_security_group_id = azurerm_network_security_group.microservices.id
}
