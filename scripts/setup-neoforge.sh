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

# 4. Resolve a versão do NeoForge para a versão do Minecraft pedida.
#    O NeoForge embute a versão do Minecraft na dele: 1.21.1 -> 21.1.x,
#    1.21 -> 21.0.x e, no esquema novo, 26.4 -> 26.4.0.x e 26.4.1 -> 26.4.1.x
NEOFORGE_MAVEN="https://maven.neoforged.net"
NEOFORGE_VERSIONS=$(curl -fsSL "$NEOFORGE_MAVEN/api/maven/versions/releases/net/neoforged/neoforge" \
  | jq -r '.versions[] | select(test("^[0-9]+([.][0-9]+){2,3}(-beta)?$"))' | sort -V)

if [ "$MINECRAFT_VERSION" = "latest" ]; then
  CANDIDATES="$NEOFORGE_VERSIONS"
else
  IFS=. read -r V1 V2 V3 <<< "$MINECRAFT_VERSION"
  if [ "$V1" = 1 ]; then
    PREFIX="$V2.$${V3:-0}."
  else
    PREFIX="$V1.$V2.$${V3:-0}."
  fi
  CANDIDATES=$(awk -v p="$PREFIX" 'index($0, p) == 1' <<< "$NEOFORGE_VERSIONS")
fi

# Prefere a última versão estável; sem nenhuma, usa a última beta
NEOFORGE_VERSION=$(awk '!/-beta$/ { s = $0 } { b = $0 } END { print (s != "" ? s : b) }' <<< "$CANDIDATES")
if [ -z "$NEOFORGE_VERSION" ]; then
  echo "Nenhuma versão do NeoForge encontrada para o Minecraft $MINECRAFT_VERSION" >&2
  exit 1
fi

if [ "$MINECRAFT_VERSION" = "latest" ]; then
  # Caminho inverso: tira a versão do Minecraft da versão do NeoForge
  IFS=. read -r V1 V2 V3 _ <<< "$${NEOFORGE_VERSION%-beta}"
  if [ "$V1" -ge 26 ]; then
    TARGET_VERSION="$V1.$V2.$V3"
  else
    TARGET_VERSION="1.$V1.$V2"
  fi
  TARGET_VERSION="$${TARGET_VERSION%.0}"
else
  TARGET_VERSION="$MINECRAFT_VERSION"
fi

# 5. Instala a JVM exigida pela versão do Minecraft (manifesto oficial da Mojang)
MANIFEST_URL="https://piston-meta.mojang.com/mc/game/version_manifest_v2.json"
VERSION_URL=$(curl -fsSL "$MANIFEST_URL" | jq -r --arg v "$TARGET_VERSION" '.versions[] | select(.id == $v) | .url')
JAVA_MAJOR=$(curl -fsSL "$VERSION_URL" | jq -r '.javaVersion.majorVersion')
$APT_GET install -y "openjdk-$${JAVA_MAJOR}-jre-headless"

# 6. Prepara a pasta, roda o instalador do NeoForge (com checagem do sha256) e
#    aceita a EULA. Os mods vão em /opt/minecraft/mods e entram no backup.
mkdir -p /opt/minecraft/logs /opt/minecraft/mods
cd /opt/minecraft
INSTALLER_URL="$NEOFORGE_MAVEN/releases/net/neoforged/neoforge/$NEOFORGE_VERSION/neoforge-$NEOFORGE_VERSION-installer.jar"
curl -fsSL "$INSTALLER_URL" -o installer.jar
echo "$(curl -fsSL "$INSTALLER_URL.sha256")  installer.jar" | sha256sum -c -
java -jar installer.jar --installServer
rm -f installer.jar installer.jar.log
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
exec java $JAVA_MEM -XX:+UseG1GC @libraries/net/neoforged/neoforge/$NEOFORGE_VERSION/unix_args.txt nogui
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
Description=Minecraft Java Server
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
