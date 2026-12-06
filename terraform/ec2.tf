# Get latest Amazon Linux 2 AMI
data "aws_ami" "amazon_linux_2" {
  most_recent = true
  owners      = ["amazon"]

  filter {
    name   = "name"
    values = ["amzn2-ami-hvm-*-x86_64-gp2"]
  }
}

# Upload your SSH public key to AWS
resource "aws_key_pair" "project_key" {
  key_name   = "tm471-project-key"
  public_key = file("~/.ssh/aws-project-key.pub")
}

# 1. Bastion Host (Public Subnet)
resource "aws_instance" "bastion" {
  ami                         = data.aws_ami.amazon_linux_2.id
  instance_type               = var.instance_type
  subnet_id                   = aws_subnet.public.id
  vpc_security_group_ids      = [aws_security_group.bastion_sg.id]
  key_name                    = aws_key_pair.project_key.key_name
  associate_public_ip_address = true

  root_block_device {
    encrypted = true
  }

  tags = {
    Name = "tm471-bastion-host"
  }
}

# 2. App / Web Server (Private Subnet)
resource "aws_instance" "app_server" {
  ami                    = data.aws_ami.amazon_linux_2.id
  instance_type          = var.instance_type
  subnet_id              = aws_subnet.private.id
  vpc_security_group_ids = [aws_security_group.private_sg.id]
  key_name               = aws_key_pair.project_key.key_name
  iam_instance_profile   = aws_iam_instance_profile.ec2_profile.name

  root_block_device {
    encrypted = true
  }

  tags = {
    Name = "tm471-app-server"
  }
}

# 3. Monitoring Server - Prometheus & Grafana (Private Subnet)
resource "aws_instance" "monitoring_server" {
  ami                    = data.aws_ami.amazon_linux_2.id
  instance_type          = var.instance_type
  subnet_id              = aws_subnet.private.id
  vpc_security_group_ids = [aws_security_group.private_sg.id]
  key_name               = aws_key_pair.project_key.key_name
  iam_instance_profile   = aws_iam_instance_profile.ec2_profile.name

  root_block_device {
    encrypted = true
  }

  tags = {
    Name = "tm471-monitoring-server"
  }
}
