# Latest Amazon Linux 2023 x86_64 AMI via official AWS SSM public parameter.
# Using the canonical SSM parameter is more reliable than AMI name wildcard
# filtering because AWS updates it atomically to the latest validated release
# without matching deprecated, release-candidate, or variant image names.
data "aws_ssm_parameter" "al2023_ami" {
  name = "/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-x86_64"
}

# Upload SSH public key to AWS
resource "aws_key_pair" "project_key" {
  key_name   = "tm471-project-key"
  public_key = file("~/.ssh/aws-project-key.pub")
}

# 1. Bastion Host (Public Subnet)
resource "aws_instance" "bastion" {
  ami                         = nonsensitive(data.aws_ssm_parameter.al2023_ami.value)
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
  ami                    = nonsensitive(data.aws_ssm_parameter.al2023_ami.value)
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

# 3. Monitoring Server - Prometheus, Alertmanager & Grafana (Private Subnet)
resource "aws_instance" "monitoring_server" {
  ami                    = nonsensitive(data.aws_ssm_parameter.al2023_ami.value)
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
