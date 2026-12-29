output "public_ip" {
  description = "IP público do servidor (SSH na 22, Minecraft na 25565, RCON na 25575)"
  value       = aws_instance.minecraft_server.public_ip
}

output "ssh_command" {
  description = "Comando de SSH deste workspace (rode de dentro da pasta do provedor)"
  value       = "ssh -i ./.ssh/${local.ssh_key_file} ubuntu@${aws_instance.minecraft_server.public_ip}"
}

output "rcon_password" {
  description = "Senha do RCON (também em .secrets/); null com o RCON desligado"
  value       = var.rcon_enabled ? random_password.rcon.result : null
  sensitive   = true
}
