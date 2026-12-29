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

resource "aws_instance" "minecraft_server" {
  ami = data.aws_ami.ubuntu.id

  instance_type = local.instance.instance_type

  associate_public_ip_address = true

  vpc_security_group_ids = [aws_security_group.minecraft_server.id]

  # Using the key created in the `apply` and stored locally as the
  # instance Key Pair
  key_name = aws_key_pair.minecraft_server.key_name

  iam_instance_profile = aws_iam_instance_profile.minecraft_server.name

  # Execution of the setup and startup minecraft server script:
  user_data                   = local.user_data
  user_data_replace_on_change = true

  # O data "aws_ami" usa most_recent: sem isso, toda AMI nova da Canonical
  # faria o proximo apply destruir e recriar a instancia.
  # associate_public_ip_address: com a instancia parada ela fica sem IP publico
  # e o provider le false; sem ignorar, ligar de volta (instance_state=running)
  # recriaria a maquina.
  lifecycle {
    ignore_changes = [ami, associate_public_ip_address]
  }

  tags = {
    Name = "${local.name_prefix}-test"
    Env  = "test"
  }
}

# Liga/desliga a instância sem precisar do AWS CLI ou do Console
resource "aws_ec2_instance_state" "minecraft_server" {
  instance_id = aws_instance.minecraft_server.id
  state       = var.instance_state
}
