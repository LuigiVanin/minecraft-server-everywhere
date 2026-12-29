# Variáveis padrão de todos os provedores deste repositório.

variable "instance_size" {
  description = "Tamanho da máquina: micro, small, medium ou large"
  type        = string
  default     = "small"

  validation {
    condition     = contains(["micro", "small", "medium", "large"], var.instance_size)
    error_message = "O valor deve ser 'micro', 'small', 'medium' ou 'large'."
  }
}

variable "minecraft_version" {
  description = "Versão do Minecraft: 'latest' ou um número como '1.21.4'"
  type        = string
  default     = "latest"

  validation {
    condition     = can(regex("^(latest|\\d+\\.\\d+(\\.\\d+)?)$", var.minecraft_version))
    error_message = "Use 'latest' ou uma versão como '1.21' ou '1.21.4'."
  }
}

variable "minecraft_server" {
  description = "Servidor de Minecraft: paper-mc, vanilla (oficial da Mojang) ou neoforge (mods)"
  type        = string
  default     = "paper-mc"

  validation {
    condition     = contains(["paper-mc", "vanilla", "neoforge"], var.minecraft_server)
    error_message = "O valor deve ser 'paper-mc', 'vanilla' ou 'neoforge'."
  }
}

variable "instance_state" {
  description = "Estado desejado da máquina: running ou stopped"
  type        = string
  default     = "running"

  validation {
    condition     = contains(["running", "stopped"], var.instance_state)
    error_message = "O valor deve ser 'running' ou 'stopped'."
  }
}

variable "rcon_enabled" {
  description = "Habilita o RCON (porta 25575) para mandar comandos ao servidor sem SSH"
  type        = bool
  default     = true
}
