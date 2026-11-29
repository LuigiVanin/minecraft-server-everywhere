output "public_ip" {
  description = "IP público do servidor (SSH na 22, Minecraft na 25565)"
  value       = aws_instance.minecraft_server.public_ip
}
