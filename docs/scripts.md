# Scripts

Dois tipos de script rodam dentro da máquina:

| Script                          | Onde fica                        | Depende do provedor? | Escolhido por               |
| ------------------------------- | -------------------------------- | -------------------- | --------------------------- |
| Setup (`setup.sh`, `setup-vanilla.sh`, `setup-neoforge.sh`) | `scripts/`                | Não                  | variável `minecraft_server` |
| `storage.sh`                    | `<provedor>/storage.sh`          | Sim                  | pasta do provedor           |

Os dois chegam à máquina pelo `user_data`. Os dois são renderizados pelo `templatefile()`
do Terraform e gravados pelo cloud-init em `/opt/minecraft/` (veja
[provedores.md](./provedores.md#user_data)).

Veja também: [estrutura.md](./estrutura.md) e [novo-provedor.md](./novo-provedor.md).

## Regra de templates

Como os scripts passam pelo `templatefile()`, `${...}` é interpolação do Terraform:

- `${java_mem}`: variável do Terraform, substituída na renderização.
- `$${JAVA_MAJOR}`: vira `${JAVA_MAJOR}` no script final (variável do bash com chaves).
- `$VAR` sem chaves: não é tocado pelo Terraform e pode ser usado normalmente.

Esquecer o `$$` faz o `plan` falhar: o Terraform tenta interpolar `${JAVA_MAJOR}` e não
encontra essa chave nas variáveis do `templatefile()`. Se o nome coincidir com uma variável
de template, o valor do Terraform é substituído sem aviso.

## Scripts de setup (`scripts/`)

| `minecraft_server` | Script                     | Servidor                                              |
| ------------------ | -------------------------- | ----------------------------------------------------- |
| `paper-mc`         | `scripts/setup.sh`         | PaperMC (API Fill v3), com checagem de sha256 do jar  |
| `vanilla`          | `scripts/setup-vanilla.sh` | Servidor oficial da Mojang (manifesto `piston-meta`)  |
| `neoforge`         | `scripts/setup-neoforge.sh` | NeoForge (instalador do Maven oficial, com sha256); mods em `/opt/minecraft/mods` |

### Interface

**Variáveis de template** (as únicas que o provedor passa):

| Variável            | Exemplo               | Uso                                          |
| ------------------- | --------------------- | -------------------------------------------- |
| `java_mem`          | `-Xms1G -Xmx1400M`    | Flags de memória no `start.sh`               |
| `minecraft_version` | `latest` ou `1.21.4`  | Versão a instalar; `latest` = última estável |
| `rcon_enabled`      | `true` ou `false`     | Liga ou desliga o RCON no `server.properties` |
| `rcon_password`     | 32 letras e números   | Senha do RCON; vazia com o RCON desligado    |

**Pré-condições:**

- Ubuntu 24.04 com `apt`, `systemd` e o usuário `ubuntu`;
- execução como root (o cloud-init garante isso);
- `/opt/minecraft/storage.sh` presente e executável;
- acesso à internet (apt, APIs do PaperMC/Mojang, bucket).

**O que o script deixa pronto:**

| Item                                  | Descrição                                                                 |
| ------------------------------------- | ------------------------------------------------------------------------- |
| `/opt/minecraft/server.jar`           | O servidor baixado (no NeoForge não existe: o servidor fica em `libraries/`) |
| `/opt/minecraft/eula.txt`             | `eula=true`                                                               |
| `/opt/minecraft/server.properties`    | Com `online-mode=false` e o RCON (`enable-rcon`, `rcon.port=25575`, `rcon.password`) garantidos; o resto é preenchido pelo servidor |
| `/opt/minecraft/start.sh`             | `java <java_mem> -XX:+UseG1GC -jar server.jar nogui` (no NeoForge, `@libraries/.../unix_args.txt` no lugar do `-jar`) |
| `/opt/minecraft/stop.sh`              | Manda `stop` ao console e espera até 180 s o servidor encerrar            |
| `/opt/minecraft/backup.sh`            | Salva o mundo em disco e chama `storage.sh backup`                        |
| `/swapfile`                           | Swap de 2G (necessário no `micro`)                                        |
| `minecraft.service` (systemd)         | Sobe o `start.sh` dentro de um `screen` chamado `minecraft`, usuário `ubuntu` |
| crontab do `ubuntu`                   | `backup.sh` a cada 30 minutos, log em `/opt/minecraft/logs/backup.log`    |

**Ordem dos passos** (igual em todos os scripts):

1. Instala `curl`, `jq` e `screen`.
2. `storage.sh install`.
3. Cria o swap.
4. Resolve a versão (`latest` → número) na API do servidor.
5. Instala o OpenJDK exigido pela versão.
6. Baixa o `server.jar` (ou roda o instalador do NeoForge) e aceita a EULA.
7. `storage.sh restore /opt/minecraft/` (falha tolerada: no primeiro deploy o bucket está vazio).
8. `configure_properties`: força `online-mode=false` e, com `rcon_enabled`, `enable-rcon=true`,
   `rcon.port=25575` e `rcon.password`; sem ele, `enable-rcon=false`. Isso vem **depois** do
   restore, senão o `server.properties` do backup desfaria a configuração.
9. Gera `start.sh`, `stop.sh` e `backup.sh`; ajusta o dono de `/opt/minecraft` para `ubuntu`.
10. Cria e inicia o `minecraft.service`.
11. Agenda o backup no cron.

### Serviço systemd

```
ExecStart    = screen -DmS minecraft /opt/minecraft/start.sh
ExecStop     = /opt/minecraft/stop.sh       # "stop" no console e espera
ExecStopPost = /opt/minecraft/backup.sh     # envia o mundo ao bucket
TimeoutStopSec = 300
Restart      = on-failure
```

Por isso parar a máquina (`instance_state=stopped`) ou reiniciar o serviço sempre gera
um backup.

### backup.sh

1. Pega um `flock` em `/tmp/minecraft-backup.lock`, para o cron e o stop não rodarem ao mesmo tempo.
2. Se o servidor está rodando: `save-off`, `save-all flush` e espera até 120 s pelo
   `Saved the game` no log. No fim, um `trap` religa o `save-on`.
3. Chama `/opt/minecraft/storage.sh backup /opt/minecraft/`.

### Adicionando um tipo de servidor (ex.: Fabric)

1. Crie `scripts/setup-<tipo>.sh` seguindo a interface acima: mesmas variáveis de template,
   mesmos arquivos gerados, chamadas ao `storage.sh` e `configure_properties` (`online-mode` e RCON).
2. Em **todos** os provedores:
   - acrescente o valor na validação de `minecraft_server` em `variables.tf`;
   - acrescente o mapeamento em `local.setup_scripts` no `locals.tf`.

## storage.sh (por provedor)

O único script que conhece o provedor. Ele isola a CLI, o bucket e a sintaxe de
sincronização, para os scripts de setup não precisarem saber nada disso.

### Interface

```bash
storage.sh install           # instala as ferramentas do provedor
storage.sh restore <dir>     # bucket → <dir>
storage.sh backup  <dir>     # <dir> → bucket
```

| Comando          | Quem chama                        | Usuário  | Requisitos                                                                                       |
| ---------------- | --------------------------------- | -------- | ------------------------------------------------------------------------------------------------ |
| `install`        | setup, passo 2                    | root     | Idempotente: se a CLI já existe, sai com 0                                                       |
| `restore <dir>`  | setup, passo 7                    | root     | Copia `backup/` do bucket para `<dir>`; com o bucket vazio não deve quebrar nada                 |
| `backup <dir>`   | `backup.sh` (cron e stop do serviço) | `ubuntu` | Envia `<dir>` para `backup/` no bucket, **excluindo** o que o setup recria                    |

**Exclusões obrigatórias no `backup`:** `server.jar`, `*.sh`, `cache/*`, `logs/*`,
`libraries/*` e `versions/*`. Excluir `*.sh` também garante que um `restore` nunca
sobrescreva o `storage.sh` e os scripts gerados pelo setup.

**Requisitos gerais:**

- `#!/bin/bash` com `set -euo pipefail`; código de saída diferente de 0 em caso de erro.
  Um comando desconhecido deve sair com 2 e mostrar o uso.
- Exportar um `PATH` completo. O cron roda com `PATH=/usr/bin:/bin`, e CLIs como a AWS CLI v2
  ficam em `/usr/local/bin`.
- Autenticar pela **identidade da máquina** (IAM role, service account), nunca com
  credenciais gravadas no script.
- Funcionar como root **e** como `ubuntu`: a CLI instalada precisa estar acessível aos dois.
- Receber a configuração do provedor (ex.: `bucket_name`) por variáveis de template.
- Layout no bucket: tudo sob o prefixo `backup/`, espelhando `/opt/minecraft/`.

### Implementação da AWS

[`aws/storage.sh`](../aws/storage.sh), variável de template `bucket_name`:

| Comando   | Implementação                                                                    |
| --------- | -------------------------------------------------------------------------------- |
| `install` | Baixa e instala a AWS CLI v2 oficial (`/usr/local/bin/aws`), se ainda não existir |
| `restore` | `aws s3 sync s3://$BUCKET_NAME/backup/ <dir>`                                    |
| `backup`  | `aws s3 sync <dir> s3://$BUCKET_NAME/backup/ --exclude ...`                      |
