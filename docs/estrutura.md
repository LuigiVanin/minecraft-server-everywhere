# Estrutura do projeto

Este documento explica como o repositório é organizado e o que acontece entre o
`terraform apply` e o servidor de Minecraft aceitando jogadores.

Veja também:

- [provedores.md](./provedores.md): a interface que todo projeto de provedor segue.
- [scripts.md](./scripts.md): a interface dos scripts de setup e do `storage.sh`.
- [novo-provedor.md](./novo-provedor.md): passo a passo para adicionar um provedor.

## Princípios

1. **Um projeto Terraform por provedor.** Cada pasta de provedor (`aws/`, e no futuro
   `gcp/` etc.) é uma raiz Terraform completa e independente, com seu próprio state, lock
   file e providers. Quem usa só a AWS não precisa de nada de outro provedor na máquina.
2. **Sem módulos compartilhados.** O que precisa existir em mais de um provedor é
   repetido em cada pasta. A consistência entre provedores vem de uma **interface comum**
   (mesmas variáveis, mesmo output, mesmo comportamento), descrita em
   [provedores.md](./provedores.md), e não de código compartilhado.
3. **Scripts de instalação agnósticos.** A instalação do servidor (Java, PaperMC,
   vanilla ou NeoForge, systemd, backup) fica em `scripts/` e é igual em todos os provedores. A única
   parte que depende do provedor, o armazenamento dos backups, fica isolada no
   `storage.sh` de cada pasta de provedor.

## Árvore

```
minecraft-server-everywhere/
├── README.md
├── docs/                    # esta documentação
├── scripts/                 # agnósticos de provedor
│   ├── setup.sh             #   instala o PaperMC     (minecraft_server = "paper-mc")
│   ├── setup-vanilla.sh     #   instala o vanilla     (minecraft_server = "vanilla")
│   └── setup-neoforge.sh    #   instala o NeoForge    (minecraft_server = "neoforge")
└── aws/                     # projeto Terraform da AWS
    ├── terraform.tf         #   versão do Terraform e providers exigidos
    ├── providers.tf         #   configuração do provider aws (região, profile, conta)
    ├── variables.tf         #   as 5 variáveis padrão (iguais em todos os provedores)
    ├── locals.tf            #   instance_size → tipo de máquina e memória da JVM; user_data
    ├── main.tf              #   AMI, instância EC2 e estado da instância
    ├── network.tf           #   security group (portas 22, 25565 e 25575 do RCON)
    ├── iam.tf               #   role + policy + instance profile para acessar o bucket
    ├── storage.tf           #   bucket S3 dos backups
    ├── ssh.tf               #   chave SSH gerada no apply
    ├── rcon.tf              #   senha do RCON gerada no apply
    ├── outputs.tf           #   public_ip, ssh_command, rcon_password
    ├── storage.sh           #   install | restore | backup no S3 (roda na instância)
    └── .terraform.lock.hcl  #   versões dos providers (versionado)
```

A divisão dos `.tf` segue o
[style guide do Terraform](https://developer.hashicorp.com/terraform/language/style#file-names):
`terraform.tf`, `providers.tf`, `variables.tf`, `locals.tf`, `main.tf` e `outputs.tf`,
mais um arquivo por grupo lógico de recursos (`network.tf`, `iam.tf`, `storage.tf`,
`ssh.tf`, `rcon.tf`), para o `main.tf` não virar um monólito.

### Arquivos gerados (fora do git)

Cada pasta de provedor gera, ao rodar o Terraform:

| Arquivo                    | O que é                                                   |
| -------------------------- | --------------------------------------------------------- |
| `.terraform/`              | providers baixados pelo `terraform init`                  |
| `terraform.tfstate*`       | state local: o registro do que existe na nuvem            |
| `terraform.tfstate.d/`     | state dos workspaces além do `default`                    |
| `.ssh/minecraft-server-key.pem` | chave privada para o SSH, gerada no `apply`          |
| `.secrets/rcon-password`   | senha do RCON, gerada no `apply` (só com `rcon_enabled`)  |
| `terraform.tfvars`         | (opcional) seus valores para as variáveis                 |

Nos outros workspaces, a chave e a senha são `.ssh/<workspace>-key.pem` e
`.secrets/<workspace>-rcon-password`. Todos, menos o `terraform.tfvars`, estão no `.gitignore`. **O state é local**: se você apagar o
`terraform.tfstate` com a infraestrutura de pé, o Terraform perde o controle dela e você
terá que apagar os recursos manualmente no console do provedor.

## Do `terraform apply` ao servidor rodando

```
terraform apply (na pasta do provedor)
  │
  ├─ cria bucket, permissões, firewall, chave SSH
  └─ cria a máquina (Ubuntu 24.04) com um user_data em #cloud-config
        │
        ▼
     cloud-init (primeiro boot)
  1. write_files: grava em /opt/minecraft/
        storage.sh  ← <provedor>/storage.sh     (renderizado com o nome do bucket)
        setup.sh    ← scripts/setup.sh, setup-vanilla.sh ou setup-neoforge.sh
                                                  (renderizado com memória da JVM e versão)
  2. runcmd: executa /opt/minecraft/setup.sh
        │
        ▼
     setup.sh
        ├─ storage.sh install            instala a CLI do provedor
        ├─ baixa o Java e o server.jar
        ├─ storage.sh restore            traz o último backup do bucket
        ├─ força online-mode=false e o RCON (ligado ou desligado)
        ├─ gera start.sh, stop.sh, backup.sh
        ├─ cria e inicia o serviço systemd "minecraft"
        └─ agenda o backup.sh no cron (a cada 30 min)
```

O `user_data` é montado em `locals.tf`. Os dois scripts vão **em base64** dentro do YAML:
eles têm acentos nos comentários, e o cloud-init falha ao ler e gravar texto não-ASCII no
`user_data`. Detalhes em [provedores.md](./provedores.md#user_data).

## Ciclo de vida

| Situação                                     | O que acontece                                                                    |
| -------------------------------------------- | --------------------------------------------------------------------------------- |
| Primeiro `apply`                             | Cria tudo; o setup roda e restaura o backup, se o bucket já tiver um               |
| A cada 30 minutos                            | O cron roda o `backup.sh`: salva o mundo em disco e envia ao bucket                |
| `instance_state = "stopped"`                 | A máquina desliga; o systemd para o servidor e o `backup.sh` envia o mundo        |
| `instance_state = "running"`                 | A **mesma** máquina liga; o systemd sobe o servidor (o setup não roda de novo)    |
| Mudar `instance_size`, `minecraft_server`, `minecraft_version`, `rcon_enabled` ou um script | O `user_data` muda e a máquina é **recriada**: a antiga faz backup ao desligar, a nova restaura |
| `terraform destroy`                          | Apaga tudo, mas **falha no bucket se ele tiver backups** (proteção do mundo)       |

O mundo vive no disco da máquina e, a cada backup, no bucket. Parar e ligar não perde
nada. Recriar a máquina depende do backup no bucket.
