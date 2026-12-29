locals {
  # Cada workspace é um servidor independente, com o nome do workspace em todos
  # os recursos e arquivos. O "default" mantém os nomes originais, sem sufixo:
  # mudá-los recriaria o servidor que já existe.
  is_default_workspace = terraform.workspace == "default"
  name_prefix          = local.is_default_workspace ? "minecraft-server" : "minecraft-server-${terraform.workspace}"
  ssh_key_file         = local.is_default_workspace ? "minecraft-server-key.pem" : "${terraform.workspace}-key.pem"
  rcon_password_file   = local.is_default_workspace ? "rcon-password" : "${terraform.workspace}-rcon-password"

  # Tradução de instance_size para a AWS, com a memória da JVM de cada tamanho.
  # Xmx fica abaixo da RAM total para sobrar espaço para o SO (~300-400 MB)
  # e para a memória da JVM fora do heap (metaspace, threads, buffers, GC).
  instance_sizes = {
    micro  = { instance_type = "t3.micro", xms = "512M", xmx = "640M" } # 1 GiB - depende do swap
    small  = { instance_type = "t3.small", xms = "1G", xmx = "1400M" }  # 2 GiB
    medium = { instance_type = "t3.medium", xms = "2G", xmx = "3G" }    # 4 GiB
    large  = { instance_type = "t3.large", xms = "4G", xmx = "6G" }     # 8 GiB
  }

  instance = local.instance_sizes[var.instance_size]
  java_mem = "-Xms${local.instance.xms} -Xmx${local.instance.xmx}"

  # Scripts de setup agnósticos de provedor, em scripts/ na raiz do repositório
  setup_scripts = {
    paper-mc = "setup.sh"
    vanilla  = "setup-vanilla.sh"
    neoforge = "setup-neoforge.sh"
  }
  setup_script = "${path.module}/../scripts/${local.setup_scripts[var.minecraft_server]}"

  # user_data em cloud-config: o cloud-init grava o storage.sh da AWS e o script
  # de setup (agnóstico) e depois roda o setup, que chama o storage.sh.
  # Os scripts vão em base64 para o user_data ficar só em ASCII: com os acentos
  # dos comentários em texto puro, o cloud-init falha ao ler e gravar os scripts.
  user_data = "#cloud-config\n${yamlencode({
    write_files = [
      {
        path        = "/opt/minecraft/storage.sh"
        permissions = "0755"
        encoding    = "b64"
        content = base64encode(templatefile("${path.module}/storage.sh", {
          bucket_name = aws_s3_bucket.minecraft_server.bucket
        }))
      },
      {
        path        = "/opt/minecraft/setup.sh"
        permissions = "0755"
        encoding    = "b64"
        content = base64encode(templatefile(local.setup_script, {
          java_mem          = local.java_mem
          minecraft_version = var.minecraft_version
          rcon_enabled      = var.rcon_enabled
          # Com o RCON desligado a senha nem chega na máquina (user_data)
          rcon_password = var.rcon_enabled ? random_password.rcon.result : ""
        }))
      },
    ]
    runcmd = [["/opt/minecraft/setup.sh"]]
  })}"
}
