# Adicionando um novo provedor

Este guia mostra como criar a pasta de um provedor novo (ex.: `gcp/`) que siga a
interface comum. Antes, leia:

- [provedores.md](./provedores.md): a interface que o projeto precisa implementar.
- [scripts.md](./scripts.md#storagesh-por-provedor): a interface do `storage.sh`.

A AWS (`aws/`) é a implementação de referência. Na dúvida, copie dela.

## Passo a passo

### 1. Crie a pasta com a mesma estrutura

```
<provedor>/
├── terraform.tf    # required_version >= 1.9.0 + providers do provedor, tls, local e random
├── providers.tf    # configuração do provider (região); conta/credenciais vêm da CLI
├── variables.tf    # CÓPIA EXATA de aws/variables.tf
├── locals.tf       # tamanhos → tipo de máquina, java_mem, setup_script, user_data
├── main.tf         # imagem, máquina, liga/desliga
├── network.tf      # firewall: entrada TCP 22 e 25565; 25575 só com rcon_enabled
├── iam.tf          # identidade da máquina com acesso ao bucket
├── storage.tf      # bucket (sem force_destroy)
├── ssh.tf          # chave SSH
├── rcon.tf         # CÓPIA EXATA de aws/rcon.tf (senha do RCON)
├── outputs.tf      # public_ip, ssh_command, rcon_password
└── storage.sh      # install | restore <dir> | backup <dir>
```

Não crie módulos compartilhados nem referencie arquivos de outra pasta de provedor. A
única referência para fora é `../scripts/`.

### 2. `terraform.tf` e `providers.tf`

Declare só os providers que esse projeto usa: o da nuvem, mais `tls` e `local` para a
chave SSH e `random` para a senha do RCON. Quem usa só esse provedor não pode precisar de nada de outra nuvem.

### 3. `variables.tf`

Copie `aws/variables.tf` e `aws/rcon.tf` sem mudanças (o `rcon.tf` não depende de nuvem).
As cinco variáveis, defaults e validações são a
interface comum ([provedores.md](./provedores.md#variáveis-entrada)).

### 4. `locals.tf`

- Mapeie cada `instance_size` para o tipo de máquina do provedor **com a RAM da tabela**
  (1, 2, 4 e 8 GiB) e mantenha `xms`/`xmx` iguais aos da AWS.
- Copie os nomes por workspace (`name_prefix`, `ssh_key_file`, `rcon_password_file`) e use
  `name_prefix` no nome de todos os recursos.
- Copie `java_mem`, `setup_scripts`, `setup_script` e o `user_data` da AWS (com
  `rcon_enabled` e `rcon_password` no `templatefile` do setup), trocando só
  as variáveis de template do `storage.sh`
  ([provedores.md](./provedores.md#user_data)).

### 5. Recursos

| Requisito                                   | Como garantir                                                                                  |
| ------------------------------------------- | ---------------------------------------------------------------------------------------------- |
| Ubuntu 24.04 LTS x86_64 com cloud-init      | Use a imagem oficial da Canonical no provedor                                                  |
| `user_data` entregue ao cloud-init          | Cada nuvem tem seu campo (AWS: `user_data`; GCP: metadata `user-data`)                         |
| Recriar quando o `user_data` muda           | Se o provedor não tiver opção própria, use `replace_triggered_by` com um `terraform_data`       |
| Não recriar quando sai imagem nova          | `ignore_changes` no campo da imagem                                                            |
| `instance_state` liga/desliga sem recriar   | Recurso ou atributo de estado do provedor                                                      |
| IP público                                  | IP efêmero basta (o output `public_ip` mostra o atual)                                         |
| RCON                                        | Regra de firewall TCP 25575 de `0.0.0.0/0` só com `var.rcon_enabled`; output `rcon_password` igual ao da AWS |
| Acesso ao bucket sem credenciais fixas      | Identidade da máquina com permissão de listar, ler, gravar e apagar objetos no bucket          |
| SSH com usuário `ubuntu`                    | Chave pública do `tls_private_key` registrada para o usuário `ubuntu`                          |
| Bucket com nome único                       | Gere o nome na criação (prefixo do provedor ou `random_id`); guarde no state                   |
| Bucket protegido                            | **Sem** `force_destroy`: o destroy falha se houver backups                                     |
| Conta pela CLI logada                       | Nada de conta, profile ou credencial fixos no código                                           |

### 6. `storage.sh`

Implemente os três comandos seguindo [scripts.md](./scripts.md#storagesh-por-provedor):
`install` idempotente, `restore` do prefixo `backup/`, `backup` com as exclusões
obrigatórias, `PATH` completo para o cron e autenticação pela identidade da máquina.

### 7. Valide

```bash
cd <provedor>
terraform init
terraform fmt -check
terraform validate
terraform plan
```

Confira:

- [ ] O `.terraform.lock.hcl` lista só providers desse provedor, mais `tls`, `local` e `random`.
- [ ] `terraform plan -var rcon_enabled=false` não tem a regra da 25575 nem o `.secrets/rcon-password`.
- [ ] `variables.tf` idêntico ao da AWS (`diff aws/variables.tf <provedor>/variables.tf`).
- [ ] `terraform plan -var instance_size=huge` falha com a mensagem da validação.
- [ ] Depois do `apply`, na máquina: `cloud-init status --long` mostra `status: done` e
      `errors: []`, e `systemctl is-active minecraft` responde `active`.
- [ ] `/opt/minecraft/backup.sh` roda como `ubuntu` e os arquivos aparecem no bucket em `backup/`.
- [ ] `instance_state=stopped` seguido de `running` mantém o mundo; um segundo `plan` sem
      mudanças mostra `No changes` (o `user_data` é estável e não recria a máquina).
- [ ] Destruir e criar de novo restaura o mundo do bucket.

### 8. Documente

- Acrescente a coluna do provedor na tabela de tamanhos em [provedores.md](./provedores.md#tamanhos-de-máquina).
- Acrescente os requisitos do provedor (CLI, login, ajustes) no [README](../README.md).

## Esboço: Google Cloud (GCP)

> **Esboço não testado**, para mostrar como os requisitos se traduzem em outra nuvem.
> Valide cada recurso na documentação do provider `hashicorp/google` antes de usar.

| AWS                                   | GCP                                                                     |
| ------------------------------------- | ----------------------------------------------------------------------- |
| `t3.micro` / `small` / `medium` / `large` | `e2-micro` / `e2-small` / `e2-medium` / `e2-standard-2`             |
| `data.aws_ami` (Canonical)            | `data.google_compute_image` (`ubuntu-os-cloud`, família `ubuntu-2404-lts-amd64`) |
| `aws_instance.user_data`              | `google_compute_instance.metadata["user-data"]`                         |
| `user_data_replace_on_change`         | `lifecycle { replace_triggered_by = [terraform_data.user_data] }`       |
| `aws_ec2_instance_state`              | `desired_status = "RUNNING"` / `"TERMINATED"`                           |
| `aws_security_group`                  | `google_compute_firewall` (+ `tags` na instância)                       |
| `aws_s3_bucket`                       | `google_storage_bucket`                                                 |
| IAM role + instance profile           | `google_service_account` + `google_storage_bucket_iam_member` (`roles/storage.objectAdmin`) |
| `aws_key_pair`                        | `metadata["ssh-keys"] = "ubuntu:<chave pública>"`                       |
| `aws s3 sync`                         | `gcloud storage rsync`                                                  |

Trecho da máquina:

```hcl
resource "terraform_data" "user_data" {
  input = local.user_data
}

resource "google_compute_instance" "minecraft_server" {
  name         = "minecraft-server"
  machine_type = local.instance.machine_type
  tags         = ["minecraft-server"]

  desired_status = var.instance_state == "running" ? "RUNNING" : "TERMINATED"

  boot_disk {
    initialize_params {
      image = data.google_compute_image.ubuntu.self_link
    }
  }

  network_interface {
    network = "default"
    access_config {} # IP público efêmero
  }

  metadata = {
    user-data = local.user_data
    ssh-keys  = "ubuntu:${tls_private_key.minecraft_server.public_key_openssh}"
  }

  service_account {
    email  = google_service_account.minecraft_server.email
    scopes = ["cloud-platform"]
  }

  lifecycle {
    ignore_changes       = [boot_disk[0].initialize_params[0].image]
    replace_triggered_by = [terraform_data.user_data]
  }
}

output "public_ip" {
  value = google_compute_instance.minecraft_server.network_interface[0].access_config[0].nat_ip
}
```

Trecho do `gcp/storage.sh`:

```bash
export PATH="/snap/bin:/usr/local/bin:/usr/bin:/bin"

case "$${1:-}" in
  install)
    command -v gcloud >/dev/null && exit 0
    snap install google-cloud-cli --classic
    ;;
  restore)
    gcloud storage rsync --recursive "gs://$BUCKET_NAME/backup/" "$2"
    ;;
  backup)
    gcloud storage rsync --recursive "$2" "gs://$BUCKET_NAME/backup/" \
      --exclude='^(server\.jar|.*\.sh|cache/.*|logs/.*|libraries/.*|versions/.*)$'
    ;;
  *)
    echo "uso: $0 install | restore <dir> | backup <dir>" >&2
    exit 2
    ;;
esac
```
