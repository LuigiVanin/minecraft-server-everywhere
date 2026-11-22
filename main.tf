terraform {

  required_version = ">= 1.5.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  
    tls = {
      source = "hashicorp/tls"
      version = "~> 4.0"
    }

      local = {
      source = "hashicorp/local"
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

resource "aws_instance" "minecraft_server" {
  ami = data.aws_ami.ubuntu.id

  instance_type = "t3.micro"

  associate_public_ip_address = true

  vpc_security_group_ids = [aws_security_group.minecraft_server.id]

  # Using the key created in the `apply` and stored locally as the
  # instance Key Pair
  key_name = aws_key_pair.minecraft_server.key_name

  tags = {
    Name = "minecraft-server-test"
    Env  = "test"
  }
}

output "ec2_public_ip" {
  value = aws_instance.minecraft_server.public_ip
}


