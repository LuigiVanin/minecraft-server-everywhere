#!/bin/bash
set -e

# 1. Atualiza o índice de pacotes e instala utilitários para consulta e download
apt-get update -y
apt-get install -y curl jq

# 2. Consulta o manifesto oficial da Mojang para obter a última release e a versão do Java exigida
MANIFEST_URL="https://piston-meta.mojang.com/mc/game/version_manifest_v2.json"
LATEST_VERSION=$(curl -fsSL "$MANIFEST_URL" | jq -r '.latest.release')
VERSION_URL=$(curl -fsSL "$MANIFEST_URL" | jq -r --arg v "$LATEST_VERSION" '.versions[] | select(.id == $v) | .url')
VERSION_JSON=$(curl -fsSL "$VERSION_URL")

JAVA_MAJOR=$(echo "$VERSION_JSON" | jq -r '.javaVersion.majorVersion')
SERVER_JAR_URL=$(echo "$VERSION_JSON" | jq -r '.downloads.server.url')

# 3. Instala a JVM compatível com a versão do Minecraft (ex.: OpenJDK 25)
apt-get install -y "openjdk-${JAVA_MAJOR}-jre-headless"

# 4. Prepara a pasta do servidor, baixa o server.jar e aceita a EULA
mkdir -p /opt/minecraft
cd /opt/minecraft
curl -fsSL "$SERVER_JAR_URL" -o server.jar
echo "eula=true" > eula.txt

# 5. Cria um atalho de inicialização ajustado para a RAM da t3.micro e ajusta permissões
cat << 'EOF' > /opt/minecraft/start.sh
#!/bin/bash
cd /opt/minecraft
java -Xms512M -Xmx850M -jar server.jar nogui
EOF

chmod +x /opt/minecraft/start.sh
chown -R ubuntu:ubuntu /opt/minecraft

# 6. Cria o serviço systemd para gerenciar o servidor automaticamente
cat << 'EOF' > /etc/systemd/system/minecraft.service
[Unit]
Description=Minecraft Java Server
After=network.target

[Service]
User=ubuntu
WorkingDirectory=/opt/minecraft
ExecStart=/usr/bin/screen -DmS minecraft /opt/minecraft/start.sh
ExecStop=/usr/bin/screen -p 0 -S minecraft -X eval 'stuff "stop"\015'
Restart=on-failure
RestartSec=10

[Install]
WantedBy=multi-user.target
EOF

# 7. Ativa e inicia o servidor imediatamente em segundo plano
systemctl daemon-reload
systemctl enable --now minecraft


# Para entrar no console interativo do Minecraft basta rodar: `screen -r minecraft`