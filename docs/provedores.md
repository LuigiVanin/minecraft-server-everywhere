# Projetos de provedor

Cada provedor de nuvem tem uma pasta própria (`aws/`, `gcp/`, ...) com um projeto
Terraform independente. Para que o uso seja o mesmo em qualquer nuvem, todo projeto de
provedor implementa a **interface** descrita aqui.

Veja também:

- [estrutura.md](./estrutura.md): visão geral do repositório e do fluxo de deploy.
- [scripts.md](./scripts.md): os scripts que rodam dentro da máquina.
- [novo-provedor.md](./novo-provedor.md): como criar a pasta de um provedor novo.

## Interface de um projeto de provedor

### Variáveis (entrada)

Todo provedor declara **exatamente** estas cinco variáveis, com os mesmos nomes, tipos,
defaults, validações e mensagens de erro. O `variables.tf` deve ser idêntico entre as pastas.

| Variável            | Tipo   | Default    | Valores aceitos                              | Efeito                                         |
| ------------------- | ------ | ---------- | -------------------------------------------- | ---------------------------------------------- |
| `instance_size`     | string | `small`    | `micro`, `small`, `medium`, `large`          | Tipo de máquina e memória da JVM               |
| `minecraft_version` | string | `latest`   | `latest` ou `X.Y` / `X.Y.Z` (ex.: `1.21.4`)  | Versão instalada pelo script de setup          |
| `minecraft_server`  | string | `paper-mc` | `paper-mc`, `vanilla`, `neoforge`            | Qual script de `scripts/` vira o setup         |
| `instance_state`    | string | `running`  | `running`, `stopped`                         | Liga ou desliga a **mesma** máquina            |
| `rcon_enabled`      | bool   | `true`     | `true`, `false`                              | Liga o RCON (porta 25575, senha gerada no `apply`) |

Variáveis específicas de um provedor (região, projeto etc.) ficam no `providers.tf`
daquele provedor, não em `variables.tf`, para não quebrar a interface comum. Conta e
credenciais **não** ficam no código: vêm da CLI do provedor logada no terminal.

### Configurando o servidor no `apply`

Como a interface é a mesma, os exemplos abaixo valem para qualquer provedor: basta rodar
de dentro da pasta dele (`cd aws`, `cd gcp`, ...). Rode o mesmo comando com `plan` no
lugar de `apply` para ver o efeito antes de aplicar.

**Só com os defaults:** PaperMC na última versão estável, máquina `small`, ligada.

```bash
terraform apply
```

**Uma variável:** um servidor maior para mais jogadores.

```bash
terraform apply -var instance_size=medium
```

**Várias variáveis:** vanilla numa versão fixa, máquina pequena.

```bash
terraform apply \
  -var minecraft_server=vanilla \
  -var minecraft_version=1.21.4 \
  -var instance_size=micro
```

**Desligar e ligar** sem perder o mundo e sem recriar a máquina:

```bash
terraform apply -var instance_state=stopped
terraform apply -var instance_state=running
```

**Arquivo `terraform.tfvars`:** fixa a sua configuração sem repetir `-var` em todo comando.
O Terraform lê esse arquivo sozinho, e um `-var` na linha de comando tem prioridade sobre ele:

```hcl
# aws/terraform.tfvars
instance_size     = "medium"
minecraft_server  = "paper-mc"
minecraft_version = "1.21.4"
```

```bash
terraform apply                                 # usa o terraform.tfvars
terraform apply -var instance_state=stopped     # mesma configuração, máquina desligada
```

**Configurações com nome:** um arquivo por cenário, escolhido com `-var-file`:

```hcl
# aws/teste.tfvars
instance_size = "micro"

# aws/jogatina.tfvars
instance_size = "large"
```

```bash
terraform apply -var-file=teste.tfvars
terraform apply -var-file=jogatina.tfvars
```

**Variáveis de ambiente:** `TF_VAR_<nome>` faz o mesmo que `-var`. É útil em scripts e CI:

```bash
export TF_VAR_instance_size=large
terraform apply
```

Cuidados:

- **Tudo que não for informado volta ao default.** Se a máquina está `micro` e você roda
  `terraform apply -var instance_state=stopped` sem o `instance_size`, o Terraform tenta
  voltar para `small`, e com isso **recria** a máquina em vez de só desligá-la. Fixe os
  valores no `terraform.tfvars` para evitar isso.
- **Ordem de prioridade**, da menor para a maior: default → `TF_VAR_*` → `terraform.tfvars`
  → `-var` e `-var-file`. Entre esses dois, vale a ordem na linha de comando, e o último vence.
- **Valores inválidos falham antes de criar qualquer coisa:**

  ```bash
  $ terraform plan -var instance_size=huge
  Error: Invalid value for variable
  O valor deve ser 'micro', 'small', 'medium' ou 'large'.
  ```

- **`instance_size`, `minecraft_server`, `minecraft_version` e `rcon_enabled` recriam a máquina.** O mundo é
  salvo no bucket antes e restaurado depois (veja o [ciclo de vida](./estrutura.md#ciclo-de-vida)).
  Confira no `plan` se aparece `must be replaced`. Só o `instance_state` liga e desliga sem
  recriar.

### Outputs (saída)

| Output      | Conteúdo                                                        |
| ----------- | --------------------------------------------------------------- |
| `public_ip` | IP público da máquina: SSH na porta 22, Minecraft na porta 25565, RCON na 25575 |
| `ssh_command` | Comando de SSH do workspace atual, com a chave certa |
| `rcon_password` | Senha do RCON (`sensitive`); `null` com `rcon_enabled = false` |

### Tamanhos de máquina

Cada provedor traduz `instance_size` para um tipo de máquina com a RAM da tabela, em
`locals.tf`. A memória da JVM (`java_mem`) depende só da RAM e **é a mesma em todos os
provedores**:

| `instance_size` | RAM    | `-Xms` | `-Xmx` | AWS         | Observação                                      |
| --------------- | ------ | ------ | ------ | ----------- | ----------------------------------------------- |
| `micro`         | 1 GiB  | 512M   | 640M   | `t3.micro`  | Depende do swap de 2G; 1–3 jogadores, no máximo |
| `small`         | 2 GiB  | 1G     | 1400M  | `t3.small`  | Poucos jogadores, sem muitos plugins            |
| `medium`        | 4 GiB  | 2G     | 3G     | `t3.medium` |                                                 |
| `large`         | 8 GiB  | 4G     | 6G     | `t3.large`  |                                                 |

O `-Xmx` é só o heap. O processo Java usa mais memória (metaspace, threads, buffers, GC),
e o Ubuntu precisa de ~300–400 MB. Por isso o `-Xmx` fica bem abaixo da RAM total: se o
processo passar da RAM, o kernel mata o Java (OOM killer) ou o servidor trava no swap.

`java_mem` é passado ao script de setup no formato exato `-Xms<xms> -Xmx<xmx>`.

### Recursos que todo provedor cria

| Função                 | O que precisa garantir                                                                       | AWS                                                        |
| ---------------------- | -------------------------------------------------------------------------------------------- | ---------------------------------------------------------- |
| Máquina                | Ubuntu 24.04 LTS x86_64, IP público, usuário `ubuntu`, cloud-init habilitado                 | `aws_instance` + `data.aws_ami`                            |
| Liga/desliga           | `instance_state` para/liga a mesma máquina, sem recriar                                      | `aws_ec2_instance_state`                                   |
| Recriar ao mudar setup | Mudança no `user_data` recria a máquina                                                      | `user_data_replace_on_change = true`                       |
| Firewall               | Entrada TCP 22 e 25565, e 25575 só com `rcon_enabled`; saída liberada (downloads e bucket)  | `aws_security_group` (`dynamic "ingress"` para o RCON)     |
| Bucket                 | Nome gerado e único por deploy; armazena `backup/`; **sem** `force_destroy`                  | `aws_s3_bucket` (`bucket_prefix`)                          |
| Identidade da máquina  | A máquina acessa o bucket sem credenciais fixas (listar, ler, gravar, apagar objetos)        | `aws_iam_role` + `aws_iam_role_policy` + instance profile  |
| Chave SSH              | `tls_private_key` RSA 4096; privada salva em `<provedor>/.ssh/minecraft-server-key.pem` (0400) | `ssh.tf` + `aws_key_pair`                                 |
| Senha RCON             | `random_password` (32, sem especiais), sempre no state; salva em `<provedor>/.secrets/rcon-password` (0400) só com `rcon_enabled` | `rcon.tf` (igual em todos os provedores) |

Cada workspace do Terraform é um deploy independente. No `default` os nomes são os
originais (ex.: `minecraft-server-key`, `.ssh/minecraft-server-key.pem`). Nos outros, todos
levam o nome do workspace (ex.: `minecraft-server-<workspace>-key`,
`.ssh/<workspace>-key.pem`, `.secrets/<workspace>-rcon-password`). Os nomes são montados no
`locals.tf` (`name_prefix`, `ssh_key_file`, `rcon_password_file`).

### user_data

O `user_data` é um `#cloud-config`, montado em `locals.tf`, com dois arquivos e um comando:

```hcl
user_data = "#cloud-config\n${yamlencode({
  write_files = [
    {
      path        = "/opt/minecraft/storage.sh"
      permissions = "0755"
      encoding    = "b64"
      content     = base64encode(templatefile("${path.module}/storage.sh", {
        # variáveis que o storage.sh do provedor precisar, ex.: bucket_name
      }))
    },
    {
      path        = "/opt/minecraft/setup.sh"
      permissions = "0755"
      encoding    = "b64"
      content     = base64encode(templatefile(local.setup_script, {
        java_mem          = local.java_mem
        minecraft_version = var.minecraft_version
        rcon_enabled      = var.rcon_enabled
        rcon_password     = var.rcon_enabled ? random_password.rcon.result : ""
      }))
    },
  ]
  runcmd = [["/opt/minecraft/setup.sh"]]
})}"
```

Regras:

- **Os dois caminhos são fixos.** O setup chama `/opt/minecraft/storage.sh`, e o `runcmd`
  executa `/opt/minecraft/setup.sh`.
- **Os scripts vão em base64** (`encoding = "b64"`), para o YAML ficar só em ASCII. Com
  texto puro, os acentos dos scripts quebram o cloud-init (`unacceptable character` ao ler
  o YAML). Não use o data source `cloudinit_config`: ele marca as partes como `7bit` e
  tem o mesmo problema.
- **O setup recebe só `java_mem`, `minecraft_version`, `rcon_enabled` e `rcon_password`.**
  Com o RCON desligado a senha vai vazia, para não ficar no `user_data`. Tudo que é do provedor vai para
  o `storage.sh`.
- O script de setup é escolhido por `minecraft_server`:

  ```hcl
  setup_scripts = {
    paper-mc = "setup.sh"
    vanilla  = "setup-vanilla.sh"
    neoforge = "setup-neoforge.sh"
  }
  setup_script = "${path.module}/../scripts/${local.setup_scripts[var.minecraft_server]}"
  ```

- O limite de `user_data` na AWS é 16 KB. O maior (NeoForge) tem ~12,5 KB, porque base64 aumenta o
  tamanho em ~33%. Se crescer demais, use gzip (`base64gzip`) ou mova arquivos para fora.

### storage.sh

Todo provedor tem um `storage.sh` na raiz da pasta, com a interface
`install | restore <dir> | backup <dir>`. A especificação completa está em
[scripts.md](./scripts.md#storagesh-por-provedor).

## Implementação de referência: AWS

| Arquivo        | Conteúdo                                                                                  |
| -------------- | ----------------------------------------------------------------------------------------- |
| `terraform.tf` | Terraform `>= 1.9.0`; providers `aws ~> 6.0`, `tls ~> 4.0`, `local ~> 2.5`, `random ~> 3.6` |
| `providers.tf` | Só `region = "us-east-1"`: conta e credenciais vêm da AWS CLI de quem roda o Terraform   |
| `variables.tf` | As 5 variáveis padrão                                                                     |
| `locals.tf`    | `instance_sizes` (`t3.*`), `java_mem`, `setup_script`, `user_data`                        |
| `main.tf`      | `data.aws_ami.ubuntu` (Ubuntu 24.04 da Canonical), `aws_instance`, `aws_ec2_instance_state` |
| `network.tf`   | `aws_security_group`: 22 e 25565 abertas para `0.0.0.0/0`; 25575 só com `rcon_enabled`    |
| `iam.tf`       | Role com `s3:ListBucket` no bucket e `s3:GetObject/PutObject/DeleteObject` em `bucket/*`  |
| `storage.tf`   | `aws_s3_bucket` com `bucket_prefix = "${local.name_prefix}-"` (nome único gerado pela AWS)    |
| `ssh.tf`       | `tls_private_key`, `local_sensitive_file` (`.ssh/`), `aws_key_pair`                       |
| `rcon.tf`      | `random_password`, `local_sensitive_file` (`.secrets/`, só com `rcon_enabled`)            |
| `outputs.tf`   | `public_ip`, `ssh_command`, `rcon_password` (`sensitive`)                                                |
| `storage.sh`   | AWS CLI v2 + `aws s3 sync` em `s3://<bucket>/backup/`                                     |

Detalhes da AWS:

- `lifecycle { ignore_changes = [ami] }` na instância: o `data.aws_ami` usa `most_recent`,
  e sem isso cada AMI nova da Canonical recriaria a máquina no apply seguinte.
- Sem Elastic IP: **o IP público muda a cada stop/start** e a cada recriação. Depois de um
  `instance_state=running`, rode `terraform apply -refresh-only` para atualizar o output.
- A conta é a das credenciais do terminal (`AWS_PROFILE` ou o profile `default`): o mesmo
  código sobe em qualquer conta sem edição. Confira com `aws sts get-caller-identity`.
- O nome do bucket é gerado na criação e fica no state. Ele não muda quando a instância é
  recriada, e por isso o mundo continua sendo restaurado do mesmo bucket.
