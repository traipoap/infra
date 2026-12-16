variable "vpc_name" {
  type        = string
  description = "Name tag for the VPC and its resources"
}

variable "cidr_block" {
  type        = list(string)
  description = "CIDR block for the VPC (first element is used as the primary CIDR)"
}

variable "subnet" {
  type        = list(string)
  description = "List of subnet CIDR blocks — one subnet per entry, spread across availability zones"
}

variable "gateway" {
  type        = string
  description = "Name tag for the internet gateway"
}