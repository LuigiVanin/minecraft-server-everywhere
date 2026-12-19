#!/bin/bash
set -euo pipefail

# Script agnóstico de provedor. Tudo que é armazenamento (bucket de backup)
# fica no storage.sh de cada provedor (aws/storage.sh, ...), que o cloud-init
# grava em /opt/minecraft/storage.sh antes deste script rodar.
#
# Este arquivo é renderizado pelo templatefile() do Terraform:
# variáveis bash com chaves precisam de dois cifrões (veja JAVA_MAJOR).
STORAGE=/opt/minecraft/storage.sh
JAVA_MEM="${java_mem}"
MINECRAFT_VERSION="${minecraft_version}"
RCON_ENABLED="${rcon_enabled}"
RCON_PASSWORD="${rcon_password}"

export DEBIAN_FRONTEND=noninteractive
# No primeiro boot o unattended-upgrades costuma segurar o lock do apt
APT_GET="apt-get -o DPkg::Lock::Timeout=300"

# 1. Instala dependências
$APT_GET update -y
$APT_GET install -y curl jq screen

# 2. Instala as ferramentas de armazenamento do provedor (ex.: AWS CLI)
"$STORAGE" install

# 3. Cria swap: no tamanho micro (1 GiB) a JVM + SO passam da RAM física
if [ ! -f /swapfile ]; then
  fallocate -l 2G /swapfile
  chmod 600 /swapfile
  mkswap /swapfile
  swapon /swapfile
  echo '/swapfile none swap sw 0 0' >> /etc/fstab
fi

# 4. Resolve a versão e a última build estável pela API Fill v3 do PaperMC
#    (a API v2 em api.papermc.io foi desativada e responde 410 Gone)
FILL_API="https://fill.papermc.io/v3/projects/paper"
fill() { curl -fsSL -A "paper-server-setup/1.0" "$FILL_API$1"; }

if [ "$MINECRAFT_VERSION" = "latest" ]; then
  # Versões mais recentes primeiro; ignora -pre/-rc e pega a primeira com build STABLE
  TARGET_VERSION=""
  for v in $(fill "" | jq -r '[.versions[][] | select(contains("-") | not)] | .[0:5][]'); do
    if fill "/versions/$v/builds?channel=STABLE" | jq -e 'length > 0' >/dev/null; then
      TARGET_VERSION="$v"
      break
    fi
  done
  if [ -z "$TARGET_VERSION" ]; then
    echo "Nenhuma versão estável do PaperMC encontrada" >&2
    exit 1
  fi
else
  TARGET_VERSION="$MINECRAFT_VERSION"
fi

BUILD_JSON=$(fill "/versions/$TARGET_VERSION/builds?channel=STABLE" | jq -c '.[0] // empty')
if [ -z "$BUILD_JSON" ]; then
  # Versão pedida explicitamente que ainda não tem build estável: usa a mais recente
  BUILD_JSON=$(fill "/versions/$TARGET_VERSION/builds/latest")
fi
PAPER_JAR_URL=$(echo "$BUILD_JSON" | jq -r '.downloads["server:default"].url')
PAPER_JAR_SHA256=$(echo "$BUILD_JSON" | jq -r '.downloads["server:default"].checksums.sha256')

# 5. Instala o Java mínimo exigido pela versão (informado pela própria API do PaperMC)
JAVA_MAJOR=$(fill "/versions/$TARGET_VERSION" | jq -r '.version.java.version.minimum // 21')
$APT_GET install -y "openjdk-$${JAVA_MAJOR}-jre-headless"

# 6. Prepara a pasta e baixa o PaperMC salvando como server.jar (com checagem do sha256)
mkdir -p /opt/minecraft/logs
cd /opt/minecraft
curl -fsSL "$PAPER_JAR_URL" -o server.jar
echo "$PAPER_JAR_SHA256  server.jar" | sha256sum -c -
echo "eula=true" > eula.txt

# 7. Restaura o mapa e configurações do bucket (se já existir backup anterior)
"$STORAGE" restore /opt/minecraft/ || true

# Propriedades forçadas no server.properties. Roda depois do restore para o
# server.properties do backup não desfazer isso; no primeiro boot o arquivo
# ainda não existe e o servidor completa o resto.
#  - online-mode=false: aceita contas fora dos servidores da Mojang (contas de teste)
#  - RCON: ligado com a senha do apply, ou desligado (rcon_enabled=false), para
#    um backup feito com o RCON ligado não religá-lo

# Grava chave=valor no server.properties: substitui a linha ou acrescenta
set_prop() {
  if grep -q "^$1=" server.properties; then
    sed -i "s|^$1=.*|$1=$2|" server.properties
  else
    echo "$1=$2" >> server.properties
  fi
}

configure_properties() {
  touch server.properties
  set_prop online-mode false
  if [ "$RCON_ENABLED" = true ]; then
    set_prop enable-rcon true
    set_prop rcon.port 25575
    set_prop rcon.password "$RCON_PASSWORD"
  else
    set_prop enable-rcon false
  fi
}

configure_properties

# 8. Cria o start.sh (memória da JVM vem do instance_size, no locals.tf do provedor)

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

# 10. Script de backup: grava o mundo em disco e entrega o envio ao storage.sh
cat << 'EOF' > /opt/minecraft/backup.sh
#!/bin/bash
set -euo pipefail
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

/opt/minecraft/storage.sh backup /opt/minecraft/
EOF
chmod +x /opt/minecraft/backup.sh

chown -R ubuntu:ubuntu /opt/minecraft

# 11. Cria serviço systemd que faz backup automático ao parar o servidor
cat << 'EOF' > /etc/systemd/system/minecraft.service
[Unit]
Description=Minecraft PaperMC Server
Wants=network-online.target
After=network-online.target

[Service]
User=ubuntu
WorkingDirectory=/opt/minecraft
ExecStart=/usr/bin/screen -DmS minecraft /opt/minecraft/start.sh
ExecStop=/opt/minecraft/stop.sh
ExecStopPost=/opt/minecraft/backup.sh
# Tempo para o "stop" salvar o mundo e depois para o backup subir pro bucket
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
