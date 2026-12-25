variable "network_name" {
  type        = string
  description = "VPC network name (mirrors the AWS vpc_name)"
  default     = "microservices"
}

variable "region" {
  type        = string
  description = "Subnet region — asia-southeast1 (Singapore) sits closest to the AWS ap-southeast-7 / Azure southeastasia stacks"
  default     = "asia-southeast1"
}

variable "vpc_cidr" {
  type        = string
  description = "Supernet shared by all three clouds (AWS subnet .0, GCP .1, Azure .2)"
  default     = "172.16.0.0/16"
}

variable "subnet_cidr" {
  type        = string
  description = "GCP subnet — the .1 slice of the shared 172.16.0.0/16 plan"
  default     = "172.16.1.0/24"
}
