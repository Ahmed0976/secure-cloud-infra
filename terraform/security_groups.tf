# Security Group for Bastion Host (Public Subnet)
resource "aws_security_group" "bastion_sg" {
  name        = "tm471-bastion-sg"
  description = "Allow SSH only from admin IP"
  vpc_id      = aws_vpc.main.id

  ingress {
    description = "SSH from Admin IP"
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = [var.admin_ip]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name = "tm471-bastion-sg"
  }
}

# Security Group for Private Instances (App & Monitoring)
resource "aws_security_group" "private_sg" {
  name        = "tm471-private-sg"
    description = "Allow SSH from Bastion and Node Exporter from private subnet"
  vpc_id      = aws_vpc.main.id

  ingress {
    description     = "SSH from Bastion Host"
    from_port       = 22
    to_port         = 22
    protocol        = "tcp"
    security_groups = [aws_security_group.bastion_sg.id]
  }

  ingress {
    description = "Node Exporter metrics from private subnet"
    from_port   = 9100
    to_port     = 9100
    protocol    = "tcp"
    self        = true
  }

  ingress {
    description     = "Grafana from Bastion SSH tunnel"
    from_port       = 3000
    to_port         = 3000
    protocol        = "tcp"
    security_groups = [aws_security_group.bastion_sg.id]
  }

  ingress {
    description     = "Prometheus from Bastion SSH tunnel"
    from_port       = 9090
    to_port         = 9090
    protocol        = "tcp"
    security_groups = [aws_security_group.bastion_sg.id]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name = "tm471-private-sg"
  }
}
