# Note: The S3 state bucket (tm471-tfstate-22512518) must exist with bucket
# versioning and default server-side encryption enabled before the first
# `terraform init`.
terraform {
  required_version = ">= 1.11.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }

  backend "s3" {
    bucket       = "tm471-tfstate-22512518"
    key          = "terraform.tfstate"
    region       = "eu-west-1"
    encrypt      = true
    use_lockfile = true
  }
}

provider "aws" {
  region = var.aws_region
}
