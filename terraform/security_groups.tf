# Security Group for Bastion Host (Public Subnet)
resource "aws_security_group" "bastion_sg" {
  name        = "tm471-bastion-sg"
  description = "Allow SSH only from admin IP and internal monitoring from private subnet"
  vpc_id      = aws_vpc.main.id

  tags = {
    Name = "tm471-bastion-sg"
  }
}

resource "aws_security_group_rule" "bastion_in_ssh" {
  type              = "ingress"
  description       = "SSH from Admin IP"
  security_group_id = aws_security_group.bastion_sg.id
  from_port         = 22
  to_port           = 22
  protocol          = "tcp"
  cidr_blocks       = [var.admin_ip]
}

resource "aws_security_group_rule" "bastion_in_node_exporter" {
  type                     = "ingress"
  description              = "Node Exporter scrape from Prometheus in private subnet"
  security_group_id        = aws_security_group.bastion_sg.id
  from_port                = 9100
  to_port                  = 9100
  protocol                 = "tcp"
  source_security_group_id = aws_security_group.private_sg.id
}

resource "aws_security_group_rule" "bastion_in_alert_relay" {
  type                     = "ingress"
  description              = "Allowlisted HTTPS relay for Alertmanager notifications from monitoring host only"
  security_group_id        = aws_security_group.bastion_sg.id
  from_port                = 8888
  to_port                  = 8888
  protocol                 = "tcp"
  source_security_group_id = aws_security_group.alert_relay_client.id
}

resource "aws_security_group_rule" "bastion_out_vpc" {
  type              = "egress"
  description       = "Internal VPC egress for SSH ProxyJump and tunnels to private hosts"
  security_group_id = aws_security_group.bastion_sg.id
  from_port         = 0
  to_port           = 0
  protocol          = "-1"
  cidr_blocks       = [var.vpc_cidr]
}

# Intentional architectural decision: The Bastion Host requires outbound HTTPS (TCP/443)
# to 0.0.0.0/0 to download Amazon Linux 2023 dnf security patches from dynamic AWS CDN
# endpoints and to forward Alertmanager notifications through its allowlisted relay to
# api.telegram.org whose edge IPs rotate dynamically.
#tfsec:ignore:aws-ec2-no-public-egress-sgr
resource "aws_security_group_rule" "bastion_out_https" {
  type              = "egress"
  description       = "Outbound HTTPS to internet for AL2023 dnf security updates and Alertmanager delivery"
  security_group_id = aws_security_group.bastion_sg.id
  from_port         = 443
  to_port           = 443
  protocol          = "tcp"
  cidr_blocks       = ["0.0.0.0/0"]
}

# Security Group for Private Instances (App & Monitoring)
resource "aws_security_group" "private_sg" {
  name        = "tm471-private-sg"
  description = "Allow SSH and tunnels from Bastion and Node Exporter within VPC"
  vpc_id      = aws_vpc.main.id

  tags = {
    Name = "tm471-private-sg"
  }
}

resource "aws_security_group_rule" "private_in_ssh" {
  type                     = "ingress"
  description              = "SSH from Bastion Host"
  security_group_id        = aws_security_group.private_sg.id
  from_port                = 22
  to_port                  = 22
  protocol                 = "tcp"
  source_security_group_id = aws_security_group.bastion_sg.id
}

resource "aws_security_group_rule" "private_in_node_exporter_self" {
  type              = "ingress"
  description       = "Node Exporter metrics between private instances"
  security_group_id = aws_security_group.private_sg.id
  from_port         = 9100
  to_port           = 9100
  protocol          = "tcp"
  self              = true
}

resource "aws_security_group_rule" "private_in_grafana" {
  type                     = "ingress"
  description              = "Grafana UI from Bastion SSH tunnel"
  security_group_id        = aws_security_group.private_sg.id
  from_port                = 3000
  to_port                  = 3000
  protocol                 = "tcp"
  source_security_group_id = aws_security_group.bastion_sg.id
}

resource "aws_security_group_rule" "private_in_prometheus" {
  type                     = "ingress"
  description              = "Prometheus UI from Bastion SSH tunnel"
  security_group_id        = aws_security_group.private_sg.id
  from_port                = 9090
  to_port                  = 9090
  protocol                 = "tcp"
  source_security_group_id = aws_security_group.bastion_sg.id
}

resource "aws_security_group_rule" "private_in_alertmanager" {
  type                     = "ingress"
  description              = "Alertmanager UI and API from Bastion SSH tunnel"
  security_group_id        = aws_security_group.private_sg.id
  from_port                = 9093
  to_port                  = 9093
  protocol                 = "tcp"
  source_security_group_id = aws_security_group.bastion_sg.id
}

resource "aws_security_group_rule" "private_out_vpc" {
  type              = "egress"
  description       = "Outbound traffic restricted strictly to internal VPC CIDR"
  security_group_id = aws_security_group.private_sg.id
  from_port         = 0
  to_port           = 0
  protocol          = "-1"
  cidr_blocks       = [var.vpc_cidr]
}

# Marker Security Group attached exclusively to the monitoring host so only
# Alertmanager can open tunnels through the Bastion HTTPS relay on TCP/8888.
# Explicit egress = [] revokes AWS's default 0.0.0.0/0 egress rule on creation.
resource "aws_security_group" "alert_relay_client" {
  name        = "tm471-alert-relay-client"
  description = "Marks the only host allowed to use the bastion HTTPS alert relay"
  vpc_id      = aws_vpc.main.id
  egress      = []

  tags = {
    Name = "tm471-alert-relay-client"
  }
}
