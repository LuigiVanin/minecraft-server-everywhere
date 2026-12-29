# Senha do RCON gerada no apply. Fica no state mesmo com o RCON desligado, para
# não mudar a cada liga/desliga. Com o RCON ligado, é salva em .secrets/ (fora
# do git), no mesmo padrão da chave SSH, para o dono repassar a quem vai usar.
# Sem caracteres especiais: vai para o server.properties via sed, sem escapes.
resource "random_password" "rcon" {
  length  = 32
  special = false
}

resource "local_sensitive_file" "rcon_password" {
  count = var.rcon_enabled ? 1 : 0

  content         = random_password.rcon.result
  filename        = "${path.module}/.secrets/${local.rcon_password_file}"
  file_permission = "0400"
}
