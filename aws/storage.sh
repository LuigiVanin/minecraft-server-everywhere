#!/bin/bash
# Armazenamento do mundo na AWS (bucket S3).
#
# Interface comum ao storage.sh de todos os provedores, usada pelos scripts
# de scripts/ (setup e backup.sh):
#   storage.sh install         instala as ferramentas do provedor
#   storage.sh restore <dir>   copia o último backup do bucket para <dir>
#   storage.sh backup  <dir>   envia <dir> para o bucket
#
# O cloud-init grava este arquivo em /opt/minecraft/storage.sh. Ele é
# renderizado pelo templatefile() do Terraform: variáveis bash com chaves
# precisam de dois cifrões.
set -euo pipefail

BUCKET_NAME="${bucket_name}"

# O cron roda com PATH=/usr/bin:/bin e a AWS CLI v2 fica em /usr/local/bin
export PATH="/usr/local/bin:/usr/bin:/bin"
export DEBIAN_FRONTEND=noninteractive

case "$${1:-}" in
  install)
    # AWS CLI v2 oficial (fica em /usr/local/bin/aws)
    command -v aws >/dev/null && exit 0
    apt-get -o DPkg::Lock::Timeout=300 install -y curl unzip
    curl -fsSL "https://awscli.amazonaws.com/awscli-exe-linux-x86_64.zip" -o /tmp/awscliv2.zip
    unzip -q /tmp/awscliv2.zip -d /tmp
    /tmp/aws/install
    rm -rf /tmp/aws /tmp/awscliv2.zip
    ;;
  restore)
    aws s3 sync "s3://$BUCKET_NAME/backup/" "$2"
    ;;
  backup)
    # Fica de fora o que o setup baixa ou gera de novo (jar, scripts, cache do PaperMC, logs)
    aws s3 sync "$2" "s3://$BUCKET_NAME/backup/" \
      --exclude "server.jar" \
      --exclude "*.sh" \
      --exclude "cache/*" \
      --exclude "logs/*" \
      --exclude "libraries/*" \
      --exclude "versions/*"
    ;;
  *)
    echo "uso: $0 install | restore <dir> | backup <dir>" >&2
    exit 2
    ;;
esac
