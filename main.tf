terraform {

  required_version = ">= 1.9.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }

    tls = {
      source  = "hashicorp/tls"
      version = "~> 4.0"
    }

    local = {
      source  = "hashicorp/local"
      version = "~> 2.5"
    }
  }
}

provider "aws" {
  region              = "us-east-1"
  profile             = "personal-PowerUser"
  allowed_account_ids = ["961868442569"]
}

resource "tls_private_key" "minecraft_server" {
  algorithm = "RSA"
  rsa_bits  = 4096
}

resource "aws_key_pair" "minecraft_server" {
  key_name   = "minecraft-server-key"
  public_key = tls_private_key.minecraft_server.public_key_openssh
}

resource "local_sensitive_file" "minecraft_server_pem" {
  content         = tls_private_key.minecraft_server.private_key_pem
  filename        = "${path.module}/.ssh/minecraft-server-key.pem"
  file_permission = "0400"
}

resource "aws_iam_role" "minecraft_server" {
  name = "minecraft-server-ec2-role"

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

# 3. Conecta a Role à instância EC2
resource "aws_iam_instance_profile" "minecraft_server" {
  name = "minecraft-server-profile"
  role = aws_iam_role.minecraft_server.name
}

resource "aws_s3_bucket" "minecraft_server" {
  bucket = "minecraft-server-bucket-128217312"
}

data "aws_ami" "ubuntu" {
  most_recent = "true"
  owners      = ["099720109477"]

  filter {
    name   = "name"
    values = ["ubuntu/images/hvm-ssd-gp3/ubuntu-noble-24.04-amd64-server-*"]
  }

  filter {
    name   = "virtualization-type"
    values = ["hvm"]
  }
}

resource "aws_security_group" "minecraft_server" {
  name = "minecraft-server-security-group"

  description = "Libera SSH e porta padrao do Minecraft"

  ingress {
    description = "SSH"
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  ingress {
    description = "Minecraft Java"
    from_port   = 25565
    to_port     = 25565
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

# Variable to control the state of the instance without having to 
# access the instance via AWS CLI or Console
variable "instance_state" {
  description = "Estado desejado da EC2: running ou stopped"
  type        = string
  default     = "running"

  validation {
    condition     = contains(["running", "stopped"], var.instance_state)
    error_message = "O valor deve ser 'running' ou 'stopped'."
  }
}

# Memoria da JVM por tipo de instancia (ver tabela no README).
# Xmx fica abaixo da RAM total para sobrar espaco para o SO (~300-400 MB)
# e para a memoria da JVM fora do heap (metaspace, threads, buffers, GC).
locals {
  jvm_memory = {
    "t3.micro"  = { xms = "512M", xmx = "640M" } # 1 GiB  - depende do swap
    "t3.small"  = { xms = "1G", xmx = "1400M" }  # 2 GiB
    "t3.medium" = { xms = "2G", xmx = "3G" }     # 4 GiB
    "t3.large"  = { xms = "4G", xmx = "6G" }     # 8 GiB
    "t3.xlarge" = { xms = "8G", xmx = "12G" }    # 16 GiB
  }
}

variable "instance_type" {
  description = "Tipo da EC2; precisa estar na tabela local.jvm_memory"
  type        = string
  default     = "t3.micro"

  validation {
    condition     = contains(keys(local.jvm_memory), var.instance_type)
    error_message = "Tipo de maquina sem configuracao de memoria da JVM em local.jvm_memory."
  }
}

variable "minecraft_server_type" {
  description = "Script de setup em scripts/: setup.sh (PaperMC, padrao) ou setup-vanilla.sh (servidor oficial da Mojang)"
  type        = string
  default     = "setup.sh"

  validation {
    condition     = contains(["setup.sh", "setup-vanilla.sh"], var.minecraft_server_type)
    error_message = "Não é uma opção válida de servidor minecraft."
  }
}

variable "minecraft_version" {
  description = "Versao do Minecraft (ex: 'latest' ou '1.21.4')"
  type        = string
  default     = "latest"
}

resource "aws_instance" "minecraft_server" {
  ami = data.aws_ami.ubuntu.id

  instance_type = var.instance_type

  associate_public_ip_address = true

  vpc_security_group_ids = [aws_security_group.minecraft_server.id]

  # Using the key created in the `apply` and stored locally as the
  # instance Key Pair
  key_name = aws_key_pair.minecraft_server.key_name

  iam_instance_profile = aws_iam_instance_profile.minecraft_server.name

  # Execution of the setup and startup minecraft server script:
  user_data = templatefile("${path.module}/scripts/${var.minecraft_server_type}", {
    bucket_name       = aws_s3_bucket.minecraft_server.bucket
    java_mem          = "-Xms${local.jvm_memory[var.instance_type].xms} -Xmx${local.jvm_memory[var.instance_type].xmx}"
    minecraft_version = var.minecraft_version
  })
  user_data_replace_on_change = true

  # O data "aws_ami" usa most_recent: sem isso, toda AMI nova da Canonical
  # faria o proximo apply destruir e recriar a instancia.
  lifecycle {
    ignore_changes = [ami]
  }

  tags = {
    Name = "minecraft-server-test"
    Env  = "test"
  }
}

resource "aws_ec2_instance_state" "minecraft_server" {
  instance_id = aws_instance.minecraft_server.id
  state       = var.instance_state
}

output "ec2_public_ip" {
  value = aws_instance.minecraft_server.public_ip
}


