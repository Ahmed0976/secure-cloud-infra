variable "aws_region" {
  description = "AWS region"
  type        = string
  default     = "eu-west-1"
}

variable "vpc_cidr" {
  description = "CIDR block for VPC"
  type        = string
  default     = "10.0.0.0/16"
}

variable "public_subnet_cidr" {
  description = "CIDR block for Public Subnet"
  type        = string
  default     = "10.0.1.0/24"
}

variable "private_subnet_cidr" {
  description = "CIDR block for Private Subnet"
  type        = string
  default     = "10.0.2.0/24"
}

variable "admin_ip" {
  description = "Admin public IP in CIDR format (e.g. x.x.x.x/32)"
  type        = string
}

variable "instance_type" {
  description = "Free Tier EC2 instance type"
  type        = string
  default     = "t3.micro"
}
