output "vpc_id" {
  description = "ID of the VPC"
  value       = aws_vpc.microservices.id
}

output "subnet_ids" {
  description = "IDs of the subnets (index matches the order of var.subnet)"
  value       = aws_subnet.microservices[*].id
}