# IAM Role for EC2 instances (Least Privilege)
resource "aws_iam_role" "ec2_role" {
  name = "tm471-ec2-least-privilege-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Action = "sts:AssumeRole"
        Effect = "Allow"
        Principal = {
          Service = "ec2.amazonaws.com"
        }
      }
    ]
  })

  tags = {
    Name = "tm471-ec2-role"
  }
}

# Minimal read-only policy for instance metadata/discovery
resource "aws_iam_role_policy" "ec2_minimal_policy" {
  name = "tm471-ec2-minimal-policy"
  role = aws_iam_role.ec2_role.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Action = [
          "ec2:DescribeInstances",
          "ec2:DescribeTags"
        ]
        Resource = "*"
      }
    ]
  })
}

resource "aws_iam_instance_profile" "ec2_profile" {
  name = "tm471-ec2-profile"
  role = aws_iam_role.ec2_role.name
}
