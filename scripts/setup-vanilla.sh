#!/bin/bash
set -euo pipefail

# Este arquivo é renderizado pelo templatefile() do Terraform:
# variáveis bash com chaves precisam de dois cifrões (veja JAVA_MAJOR).
BUCKET_NAME="${bucket_name}"
JAVA_MEM="${java_mem}"
MINECRAFT_VERSION="${minecraft_version}"

export DEBIAN_FRONTEND=noninteractive
# No primeiro boot o unattended-upgrades costuma segurar o lock do apt
APT_GET="apt-get -o DPkg::Lock::Timeout=300"

# 1. Instala dependências (incluindo unzip para a AWS CLI v2)
$APT_GET update -y
$APT_GET install -y curl jq screen unzip

# 2. Instala a AWS CLI v2 oficial (fica em /usr/local/bin/aws)
curl -fsSL "https://awscli.amazonaws.com/awscli-exe-linux-x86_64.zip" -o /tmp/awscliv2.zip
unzip -q /tmp/awscliv2.zip -d /tmp
/tmp/aws/install
rm -rf /tmp/aws /tmp/awscliv2.zip

# 3. Cria swap: no t3.micro (1 GiB) a JVM + SO passam da RAM física
if [ ! -f /swapfile ]; then
  fallocate -l 2G /swapfile
  chmod 600 /swapfile
  mkswap /swapfile
  swapon /swapfile
  echo '/swapfile none swap sw 0 0' >> /etc/fstab
fi

# 4. Resolve a versão do Minecraft e consulta o manifesto oficial da Mojang
MANIFEST_URL="https://piston-meta.mojang.com/mc/game/version_manifest_v2.json"
if [ "$MINECRAFT_VERSION" = "latest" ]; then
  TARGET_VERSION=$(curl -fsSL "$MANIFEST_URL" | jq -r '.latest.release')
else
  TARGET_VERSION="$MINECRAFT_VERSION"
fi

VERSION_URL=$(curl -fsSL "$MANIFEST_URL" | jq -r --arg v "$TARGET_VERSION" '.versions[] | select(.id == $v) | .url')
VERSION_JSON=$(curl -fsSL "$VERSION_URL")

JAVA_MAJOR=$(echo "$VERSION_JSON" | jq -r '.javaVersion.majorVersion')
SERVER_JAR_URL=$(echo "$VERSION_JSON" | jq -r '.downloads.server.url')

# 5. Instala a JVM compatível com a versão do Minecraft
$APT_GET install -y "openjdk-$${JAVA_MAJOR}-jre-headless"

# 6. Prepara a pasta, baixa o server.jar oficial e aceita a EULA
mkdir -p /opt/minecraft/logs
cd /opt/minecraft
curl -fsSL "$SERVER_JAR_URL" -o server.jar
echo "eula=true" > eula.txt

# 7. Restaura o mapa e configurações do S3 (se já existir backup anterior)
/usr/local/bin/aws s3 sync "s3://$BUCKET_NAME/backup/" /opt/minecraft/ || true

# 8. Cria o start.sh (memória da JVM vem de local.jvm_memory no main.tf)

cat << EOF > /opt/minecraft/start.sh
#!/bin/bash
cd /opt/minecraft
exec java $JAVA_MEM -XX:+UseG1GC -jar server.jar nogui
EOF
chmod +x /opt/minecraft/start.sh

# 9. Script de parada: manda "stop" no console e ESPERA o servidor encerrar.
#    Sem a espera, o systemd mata o processo logo após o ExecStop retornar.
cat << 'EOF' > /opt/minecraft/stop.sh
#!/bin/bash
screen -p 0 -S minecraft -X eval 'stuff "stop"\015' || exit 0
for _ in $(seq 1 180); do
  screen -list | grep '\.minecraft[[:space:]]' >/dev/null || exit 0
  sleep 1
done
echo "Servidor não encerrou em 180s" >&2
exit 1
EOF
chmod +x /opt/minecraft/stop.sh

# 10. Script de backup
cat << EOF > /opt/minecraft/backup.sh
#!/bin/bash
BUCKET_NAME="$BUCKET_NAME"
EOF
cat << 'EOF' >> /opt/minecraft/backup.sh
set -euo pipefail
# O cron roda com PATH=/usr/bin:/bin e a AWS CLI v2 fica em /usr/local/bin
export PATH="/usr/local/bin:/usr/bin:/bin"
LOG=/opt/minecraft/logs/latest.log

# Evita dois backups ao mesmo tempo (cron + parada do serviço)
exec 9>/tmp/minecraft-backup.lock
flock -w 600 9

send() { screen -p 0 -S minecraft -X eval "stuff \"$1\"\015"; }

if screen -list | grep '\.minecraft[[:space:]]' >/dev/null; then
  trap 'send "save-on" 2>/dev/null || true' EXIT
  START_LINE=$(wc -l 2>/dev/null < "$LOG" || echo 0)
  send "save-off"
  send "save-all flush"
  # Espera o servidor confirmar que terminou de gravar o mundo
  SAVED=false
  for _ in $(seq 1 120); do
    if tail -n +"$((START_LINE + 1))" "$LOG" 2>/dev/null | grep "Saved the game" >/dev/null; then
      SAVED=true
      break
    fi
    sleep 1
  done
  [ "$SAVED" = true ] || echo "Aviso: save-all não confirmou em 120s, sincronizando mesmo assim" >&2
fi

aws s3 sync /opt/minecraft/ "s3://$BUCKET_NAME/backup/" \
  --exclude "server.jar" \
  --exclude "*.sh" \
  --exclude "cache/*" \
  --exclude "logs/*" \
  --exclude "libraries/*" \
  --exclude "versions/*"
EOF
chmod +x /opt/minecraft/backup.sh

chown -R ubuntu:ubuntu /opt/minecraft

# 11. Cria serviço systemd que faz backup automático ao parar o servidor
cat << 'EOF' > /etc/systemd/system/minecraft.service
[Unit]
Description=Minecraft Java Server
Wants=network-online.target
After=network-online.target

[Service]
User=ubuntu
WorkingDirectory=/opt/minecraft
ExecStart=/usr/bin/screen -DmS minecraft /opt/minecraft/start.sh
ExecStop=/opt/minecraft/stop.sh
ExecStopPost=/opt/minecraft/backup.sh
# Tempo para o "stop" salvar o mundo e depois para o backup subir pro S3
TimeoutStopSec=300
Restart=on-failure
RestartSec=10

[Install]
WantedBy=multi-user.target
EOF

systemctl daemon-reload
systemctl enable --now minecraft

# 12. Agenda backup automático a cada 30 minutos para o usuário ubuntu
(crontab -u ubuntu -l 2>/dev/null || true; echo "*/30 * * * * /opt/minecraft/backup.sh >> /opt/minecraft/logs/backup.log 2>&1") | crontab -u ubuntu -
