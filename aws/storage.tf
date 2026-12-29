# Bucket com os backups do mundo (usado pelo storage.sh na instância).
# O nome é gerado pela AWS a partir do prefixo (ex.: minecraft-server-20261129...)
# na criação e fica guardado no state: é único por deploy e não muda quando a
# instância é recriada, então o mundo continua sendo restaurado do mesmo bucket.
resource "aws_s3_bucket" "minecraft_server" {
  bucket_prefix = "${local.name_prefix}-"

  # O S3 só aceita minúsculas, números e hífens, e o bucket_prefix tem no máximo
  # 37 caracteres: sobram 19 para o nome do workspace.
  lifecycle {
    precondition {
      condition     = can(regex("^[a-z0-9]([a-z0-9-]{0,17}[a-z0-9])?$", terraform.workspace))
      error_message = "O nome do workspace deve ter até 19 caracteres, só com letras minúsculas, números e hífens (sem hífen no começo ou no fim)."
    }
  }
}
