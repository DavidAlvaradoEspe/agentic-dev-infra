resource "aws_vpc" "this" {
  cidr_block           = var.vpc_cidr
  enable_dns_hostnames = true
  enable_dns_support   = true
  tags                 = { Name = var.name }
}

resource "aws_subnet" "workstation" {
  vpc_id                  = aws_vpc.this.id
  cidr_block              = var.subnet_cidr
  map_public_ip_on_launch = false
  tags                    = { Name = "${var.name}-egress" }
}

resource "aws_internet_gateway" "this" {
  vpc_id = aws_vpc.this.id
  tags   = { Name = var.name }
}

resource "aws_route_table" "egress" {
  vpc_id = aws_vpc.this.id

  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.this.id
  }

  tags = { Name = "${var.name}-egress" }
}

resource "aws_route_table_association" "workstation" {
  subnet_id      = aws_subnet.workstation.id
  route_table_id = aws_route_table.egress.id
}

resource "aws_security_group" "workstation" {
  name        = var.name
  description = "Outbound traffic for the workstation. No inbound rules."
  vpc_id      = aws_vpc.this.id
}

resource "aws_vpc_security_group_egress_rule" "web" {
  for_each = { http = 80, https = 443 }

  security_group_id = aws_security_group.workstation.id
  description       = "Outbound ${each.key} for packages, SSM, Tailscale and developer tools"
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "tcp"
  from_port         = each.value
  to_port           = each.value
}

resource "aws_vpc_security_group_egress_rule" "stun" {
  security_group_id = aws_security_group.workstation.id
  description       = "Tailscale STUN"
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "udp"
  from_port         = 3478
  to_port           = 3478
}

output "subnet_id" {
  value      = aws_subnet.workstation.id
  depends_on = [aws_route_table_association.workstation]
}

output "security_group_id" {
  value      = aws_security_group.workstation.id
  depends_on = [aws_vpc_security_group_egress_rule.web, aws_vpc_security_group_egress_rule.stun]
}
