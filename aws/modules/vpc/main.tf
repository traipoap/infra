data "aws_availability_zones" "available" {
  state = "available"
}

resource "aws_vpc" "microservices" {
  cidr_block = var.cidr_block[0]

  tags = {
    Name = var.vpc_name
  }
}

resource "aws_subnet" "microservices" {
  count             = length(var.subnet)
  vpc_id            = aws_vpc.microservices.id
  cidr_block        = var.subnet[count.index]
  availability_zone = data.aws_availability_zones.available.names[count.index]

  tags = {
    Name = "${var.vpc_name}-subnet-${count.index}"
  }
}

resource "aws_internet_gateway" "igw" {
  vpc_id = aws_vpc.microservices.id

  tags = {
    Name = var.gateway
  }
}

resource "aws_route_table" "microservices" {
  vpc_id = aws_vpc.microservices.id

  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.igw.id
  }

  tags = {
    Name = var.vpc_name
  }
}

resource "aws_route_table_association" "microservices" {
  count          = length(aws_subnet.microservices)
  subnet_id      = aws_subnet.microservices[count.index].id
  route_table_id = aws_route_table.microservices.id
}

resource "aws_security_group" "microservices" {
  vpc_id = aws_vpc.microservices.id

  ingress {
    protocol  = -1
    self      = true
    from_port = 0
    to_port   = 0
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

resource "aws_network_acl" "microservices" {
  vpc_id = aws_vpc.microservices.id

  ingress {
    protocol   = -1
    rule_no    = 100
    action     = "allow"
    cidr_block = "0.0.0.0/0"
    from_port  = 0
    to_port    = 0
  }

  egress {
    protocol   = -1
    rule_no    = 100
    action     = "allow"
    cidr_block = "0.0.0.0/0"
    from_port  = 0
    to_port    = 0
  }
}