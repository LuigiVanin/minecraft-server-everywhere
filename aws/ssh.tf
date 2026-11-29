# Chave SSH gerada no apply: a privada fica em .ssh/ (fora do git) e a
# pública é cadastrada como Key Pair da instância.
resource "tls_private_key" "minecraft_server" {
  algorithm = "RSA"
  rsa_bits  = 4096
}

resource "local_sensitive_file" "minecraft_server_pem" {
  content         = tls_private_key.minecraft_server.private_key_pem
  filename        = "${path.module}/.ssh/minecraft-server-key.pem"
  file_permission = "0400"
}

resource "aws_key_pair" "minecraft_server" {
  key_name   = "minecraft-server-key"
  public_key = tls_private_key.minecraft_server.public_key_openssh
}
