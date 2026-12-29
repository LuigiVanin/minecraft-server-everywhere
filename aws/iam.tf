resource "aws_iam_role" "minecraft_server" {
  name = "${local.name_prefix}-ec2-role"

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
}

resource "aws_iam_role_policy" "minecraft_s3_access" {
  name = "minecraft-s3-access"
  role = aws_iam_role.minecraft_server.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Action = [
          "s3:ListBucket"
        ]
        Resource = aws_s3_bucket.minecraft_server.arn
      },
      {
        Effect = "Allow"
        Action = [
          "s3:GetObject",
          "s3:PutObject",
          "s3:DeleteObject"
        ]
        Resource = "${aws_s3_bucket.minecraft_server.arn}/*"
      }
    ]
  })
}

# Conecta a Role à instância EC2
resource "aws_iam_instance_profile" "minecraft_server" {
  name = "${local.name_prefix}-profile"
  role = aws_iam_role.minecraft_server.name
}
