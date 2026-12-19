output "public_ip" {
  description = "IP público do servidor (SSH na 22, Minecraft na 25565, RCON na 25575)"
  value       = aws_instance.minecraft_server.public_ip
}

output "rcon_password" {
  description = "Senha do RCON (também em .secrets/rcon-password); null com o RCON desligado"
  value       = var.rcon_enabled ? random_password.rcon.result : null
  sensitive   = true
}
