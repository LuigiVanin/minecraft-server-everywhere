# minecraft-server-everywhere

Suba o seu próprio servidor de **Minecraft: Java Edition** na nuvem com um
`terraform apply`, e desligue quando ninguém estiver jogando para não pagar à toa.

O projeto cria a máquina, o firewall, o acesso SSH e RCON e um bucket de backup, e instala o
servidor (PaperMC, vanilla ou NeoForge) sozinho no primeiro boot. O mundo é salvo no bucket a cada
30 minutos e sempre que a máquina desliga, então dá para parar, ligar, trocar o tamanho
da máquina ou recriar tudo sem perder o progresso.

Cada provedor de nuvem é um projeto Terraform independente, numa pasta com o nome dele.
Todos têm as mesmas variáveis e funcionam do mesmo jeito. Hoje o provedor disponível é a
**AWS** (`aws/`).

- Como o repositório é organizado: [docs/estrutura.md](docs/estrutura.md)
- A interface comum dos provedores: [docs/provedores.md](docs/provedores.md)
- Os scripts que rodam na máquina: [docs/scripts.md](docs/scripts.md)
- Como adicionar um provedor: [docs/novo-provedor.md](docs/novo-provedor.md)

## Requisitos

| Requisito                       | Detalhes                                                                                           |
| ------------------------------- | -------------------------------------------------------------------------------------------------- |
| Linux                           | Testado no Ubuntu (WSL2). macOS também deve funcionar; no Windows, use o WSL2                       |
| [Terraform](https://developer.hashicorp.com/terraform/install) `>= 1.9.0` | `terraform version`                                                       |
| Cliente SSH                     | `ssh` (OpenSSH), para acessar a máquina                                                            |
| Conta no provedor               | Com permissão para criar máquinas, redes, buckets e IAM. **Gera custo**                            |
| CLI do provedor, autenticada    | O Terraform usa as credenciais dela                                                                |
| Minecraft: Java Edition         | O cliente, para jogar                                                                              |

### AWS

Não é preciso editar nenhum arquivo: **a conta onde o servidor sobe é a da AWS CLI
logada no terminal**.

1. Instale a [AWS CLI v2](https://docs.aws.amazon.com/cli/latest/userguide/getting-started-install.html)
   e faça login (ex.: `aws login --profile <profile>` ou `aws configure sso`).
2. Aponte o terminal para esse profile e confira a conta antes de rodar o Terraform:
   ```bash
   export AWS_PROFILE=<profile>     # dispensável se você usa o profile "default"
   aws sts get-caller-identity      # mostra o ID da conta que vai receber o servidor
   ```

A região é `us-east-1`, definida em [`aws/providers.tf`](aws/providers.tf). O bucket de
backup ganha um nome único gerado pela AWS (`minecraft-server-<sufixo>`). Para ter
mais de um servidor na mesma conta, use [workspaces](#mais-de-um-servidor-workspaces).

## Como rodar

Tudo roda de dentro da pasta do provedor:

```bash
cd aws
terraform init      # baixa os providers (só na primeira vez)
terraform plan      # mostra o que vai ser criado
terraform apply     # cria a infraestrutura e o servidor
```

O apply leva cerca de 1 minuto. Depois, a máquina ainda instala o servidor no primeiro
boot, o que leva de **3 a 5 minutos**. Para jogar, adicione o servidor no Minecraft com o
IP do output:

```bash
terraform output -raw public_ip     # ex.: 3.93.59.36  →  no jogo: 3.93.59.36:25565
```

Para apagar tudo:

```bash
terraform destroy
```

> O `destroy` **falha no bucket** se ele tiver backups (`BucketNotEmpty`). É de propósito,
> para não apagar o mundo por engano. Para apagar de vez, destrua primeiro a máquina
> (`terraform destroy -target=aws_instance.minecraft_server`, que faz um último backup ao
> desligar), esvazie o bucket e rode o `destroy` de novo:
>
> ```bash
> BUCKET=$(echo 'aws_s3_bucket.minecraft_server.bucket' | terraform console | tr -d '"')
> aws s3 rm "s3://$BUCKET/" --recursive
> terraform destroy
> ```

## Argumentos do `terraform apply`

Todos os provedores aceitam as mesmas variáveis ([docs/provedores.md](docs/provedores.md#variáveis-entrada)):

| Variável            | Default    | Valores                              | O que faz                                    |
| ------------------- | ---------- | ------------------------------------ | -------------------------------------------- |
| `instance_size`     | `small`    | `micro`, `small`, `medium`, `large`  | Tamanho da máquina (1, 2, 4 ou 8 GiB de RAM) |
| `minecraft_version` | `latest`   | `latest` ou uma versão, ex.: `1.21.4` | Versão do Minecraft                         |
| `minecraft_server`  | `paper-mc` | `paper-mc`, `vanilla`, `neoforge`    | PaperMC (plugins, mais leve), o oficial da Mojang ou NeoForge (mods) |
| `instance_state`    | `running`  | `running`, `stopped`                 | Liga ou desliga a máquina                    |
| `rcon_enabled`      | `true`     | `true`, `false`                      | Liga o [RCON](#rcon-comandos-sem-ssh) na porta 25575 |

Passe os valores com `-var`:

```bash
terraform apply -var instance_size=medium
terraform apply -var minecraft_server=vanilla -var minecraft_version=1.21.4
```

Ou fixe seus valores num `terraform.tfvars` dentro da pasta do provedor, lido
automaticamente por `plan` e `apply`:

```hcl
# aws/terraform.tfvars
instance_size     = "medium"
minecraft_version = "1.21.4"
```

> **Um `apply` sem `-var` usa os defaults** para tudo que não estiver no
> `terraform.tfvars`. Por exemplo, um `terraform apply` puro numa máquina `micro` a troca
> para `small`, e uma máquina parada volta a ligar (`instance_state = "running"`).

### Desligar e ligar o servidor

```bash
terraform apply -var instance_state=stopped   # desliga (faz backup antes)
terraform apply -var instance_state=running   # liga a mesma máquina, com o mesmo mundo
terraform apply -refresh-only                 # atualiza o public_ip: ele muda a cada stop/start
```

Com a máquina parada você não paga pela máquina, só pelo disco e pelo bucket.

### O que recria a máquina

| Mudança                                                 | Efeito                                              |
| ------------------------------------------------------- | --------------------------------------------------- |
| `instance_state`                                        | Só liga/desliga; nada é recriado                    |
| `instance_size`, `minecraft_server`, `minecraft_version`, `rcon_enabled` | **Recria a máquina**              |
| Editar `scripts/*.sh` ou `<provedor>/storage.sh`        | **Recria a máquina** no próximo `apply`, qualquer que seja |

A recriação é segura para o mundo: a máquina antiga faz backup ao desligar e a nova o
restaura. O IP muda. Sempre confira no `terraform plan` se aparece
`aws_instance.minecraft_server must be replaced`.

## Mais de um servidor (workspaces)

Cada workspace do Terraform é um servidor independente: máquina, bucket, chave SSH, senha
do RCON e state próprios. O nome do workspace entra em todos os nomes:

| Item          | Workspace `default` (nomes originais) | Workspace `create`               |
| ------------- | ------------------------------------- | -------------------------------- |
| Recursos      | `minecraft-server-*`                  | `minecraft-server-create-*`      |
| Bucket        | `minecraft-server-<sufixo>`           | `minecraft-server-create-<sufixo>` |
| Chave SSH     | `.ssh/minecraft-server-key.pem`       | `.ssh/create-key.pem`            |
| Senha do RCON | `.secrets/rcon-password`              | `.secrets/create-rcon-password`  |

```bash
terraform workspace new create      # cria o workspace e já entra nele
terraform apply -var minecraft_server=neoforge -var minecraft_version=1.21.1 -var instance_size=large

terraform workspace show            # em qual servidor estou? confira antes de todo apply
terraform workspace select default  # volta para o primeiro servidor
```

O nome aceita até 19 caracteres: letras minúsculas, números e hífens. O
`terraform.tfvars` vale para **todos** os workspaces; para fixar valores de um só, use um
arquivo por servidor (`terraform apply -var-file=create.tfvars`).

> Rodar o `apply` de um servidor com outro workspace selecionado **recria o servidor
> errado**. Num workspace novo, o plano deve mostrar `0 to change, 0 to destroy`.

### Mods (NeoForge)

`minecraft_server=neoforge` instala só o NeoForge, sem nenhum mod. Copie os `.jar` para
`/opt/minecraft/mods` e reinicie com `sudo systemctl restart minecraft`. Os mods entram no
backup.

## Acessando a máquina

A chave SSH é gerada no `apply` e fica em `aws/.ssh/minecraft-server-key.pem`. De dentro
de `aws/`:

```bash
ssh -i ./.ssh/minecraft-server-key.pem ubuntu@$(terraform output -raw public_ip)
```

Em outro workspace a chave tem outro nome: `terraform output -raw ssh_command` mostra o
comando pronto.

> Se o SSH ficar parado em `Connecting to ...` sem resposta, confira o IP: um IP errado
> (ou antigo, de antes de um stop/start) não responde nada. Chave errada dá
> `Permission denied` na hora.

## Checando o servidor

Dentro da máquina, via SSH:

```bash
# Espera o setup do primeiro boot terminar (ou mostra que já terminou)
cloud-init status --wait

# Resultado detalhado do setup: espere "status: done" e "errors: []"
cloud-init status --long

# Saída completa do setup (útil quando algo falha no primeiro boot)
sudo tail -n 50 /var/log/cloud-init-output.log

# Status do serviço do Minecraft
sudo systemctl status minecraft

# Log do servidor em tempo real (Ctrl+C só sai do tail, não para o servidor)
tail -f /opt/minecraft/logs/latest.log

# Confirma que as portas 25565 (jogo) e 25575 (RCON) estão escutando
ss -tulpn | grep -E '25565|25575'

# Backups: log do cron e backup manual
tail -n 20 /opt/minecraft/logs/backup.log
/opt/minecraft/backup.sh

# Reinicia o servidor (faz backup no stop)
sudo systemctl restart minecraft
```

### Console do servidor

O servidor roda dentro de um `screen` chamado `minecraft`:

```bash
screen -r minecraft
```

Para **sair do console sem derrubar o servidor**, use `Ctrl+A` e depois `D`. `Ctrl+C`
dentro do console encerra o servidor.

Comandos úteis no console:

```
whitelist on                 # liga a whitelist (faça isso num servidor novo)
whitelist add <jogador>      # libera um jogador
whitelist list               # lista os liberados
op <jogador>                 # dá permissão de operador
list                         # jogadores online
save-all                     # grava o mundo em disco agora
```

### RCON (comandos sem SSH)

O RCON manda comandos do console pela rede, sem SSH. Vem ligado (`rcon_enabled = true`),
na porta **25575**, com uma senha de 32 caracteres gerada no `apply`. De dentro de `aws/`:

```bash
cat .secrets/rcon-password            # a senha, salva no apply (fora do git)
terraform output -raw rcon_password   # a mesma senha, pelo output
```

Quem vai mandar comandos precisa de um cliente RCON, por conta de cada um, e do IP e da
senha, que você repassa. Com o [`rcon-cli`](https://github.com/itzg/rcon-cli/releases)
(a versão 1.10.0 só tem builds para Linux e macOS; no Windows, use o WSL2):

```bash
rcon-cli --host <ip> --port 25575 --password '<senha>' list   # um comando
rcon-cli --host <ip> --port 25575 --password '<senha>'        # sessão interativa
```

> **O RCON não tem criptografia** e não limita tentativas de senha, e a porta fica aberta
> para a internet. Quem tiver a senha tem o console do servidor (não a máquina). Para
> desligar: `terraform apply -var rcon_enabled=false`. Isso fecha a porta, apaga
> `.secrets/rcon-password` e **recria a máquina**. A senha continua a mesma ao religar.
> Para manter desligado, fixe `rcon_enabled = false` no `terraform.tfvars`: um `apply` sem
> ele volta ao default `true`, reabre a porta e recria a máquina de novo.

Num deploy anterior ao RCON, rode `terraform init` antes do `plan` (para baixar o provider
`random`). O primeiro `apply` com o RCON **recria a máquina** (com backup e restore do
mundo, como em qualquer recriação) e o IP muda.

### Modo offline e whitelist

Os scripts configuram `online-mode=false` para aceitar contas de teste fora dos servidores
da Mojang. Sem essa verificação, **qualquer pessoa pode entrar com qualquer nome**, e a
porta 25565 é aberta para a internet. Num servidor novo, rode `whitelist on` e adicione
só os jogadores que você conhece. A whitelist vai junto no backup e sobrevive a recriações
da máquina.

## Memória e tamanhos (AWS)

| `instance_size` | Tipo        | RAM   | `-Xms` | `-Xmx` | Observação                                      |
| --------------- | ----------- | ----- | ------ | ------ | ----------------------------------------------- |
| `micro`         | `t3.micro`  | 1 GiB | 512M   | 640M   | Depende do swap de 2G; 1–3 jogadores, no máximo |
| `small`         | `t3.small`  | 2 GiB | 1G     | 1400M  | Poucos jogadores, sem muitos plugins            |
| `medium`        | `t3.medium` | 4 GiB | 2G     | 3G     |                                                 |
| `large`         | `t3.large`  | 8 GiB | 4G     | 6G     |                                                 |

A tradução fica em [`aws/locals.tf`](aws/locals.tf). Por que o `-Xmx` fica abaixo da RAM e
a tabela dos outros provedores: [docs/provedores.md](docs/provedores.md#tamanhos-de-máquina).
