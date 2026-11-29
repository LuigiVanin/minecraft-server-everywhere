# Bucket com os backups do mundo (usado pelo storage.sh na instância).
# O nome é gerado pela AWS a partir do prefixo (ex.: minecraft-server-20261129...)
# na criação e fica guardado no state: é único por deploy e não muda quando a
# instância é recriada, então o mundo continua sendo restaurado do mesmo bucket.
resource "aws_s3_bucket" "minecraft_server" {
  bucket_prefix = "minecraft-server-"
}
