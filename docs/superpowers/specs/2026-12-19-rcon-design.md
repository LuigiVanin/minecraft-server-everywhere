# RCON no servidor — design

## Por quê

Mandar comandos ao servidor (`whitelist add`, `op`, `list`, ...) sem abrir SSH e
`screen -r minecraft`. Quem vai usar são várias pessoas, de redes diferentes. O dono da
infraestrutura repassa o IP e a senha. O repositório só entrega o servidor pronto para
receber conexões RCON.

## Objetivos

- Abrir a porta RCON (25575/TCP) no firewall do provedor.
- Gerar uma senha forte no `apply` e gravá-la em `aws/.secrets/rcon-password`, no mesmo
  padrão da chave SSH (`local_sensitive_file`, permissão `0400`, fora do git).
- Configurar o RCON no `server.properties` nos dois setups, PaperMC e vanilla.
- Variável `rcon_enabled` (bool, default `true`) na interface comum, para quem não quer o
  RCON desligá-lo no `apply`.

## Fora do escopo

- Script cliente ou wrapper no repositório. Como usar o `rcon-cli` é com o dono da infra.
- Trocar o `screen` do `backup.sh` e do `stop.sh` por RCON.
- Restringir a porta a uma lista de IPs.

## Riscos aceitos (versão de testes)

- O protocolo RCON não tem criptografia e não limita tentativas. A porta fica aberta para
  `0.0.0.0/0`. O pior caso é alguém ganhar o console do Minecraft, não a máquina.
- A senha também fica no state do Terraform, no `user_data` da instância e no backup do
  `server.properties` no bucket.

## Abordagens consideradas

1. **Só infraestrutura (escolhida):** porta, senha e configuração do servidor. O cliente
   fica por conta de cada um.
2. Infraestrutura mais um script `./rcon` que descobre o IP e a senha. Descartada: o dono
   repassa os dados, e o script seria mais uma coisa para manter.
3. Porta liberada só para o IP de quem roda o `apply`, ou túnel SSH. Descartadas: várias
   pessoas usam, de redes diferentes.

## Design

| Arquivo | Mudança |
| --- | --- |
| `aws/variables.tf` | `variable "rcon_enabled"`: `bool`, default `true`, descrição "Habilita o RCON (porta 25575) para mandar comandos ao servidor sem SSH". Entra na interface comum: o `variables.tf` continua idêntico entre provedores, agora com cinco variáveis |
| `aws/terraform.tf` | Adiciona o provider `hashicorp/random` (`~> 3.6`). O `.terraform.lock.hcl` é atualizado por `terraform init -upgrade` |
| `aws/rcon.tf` (novo) | `random_password` com 32 caracteres, sem especiais, para não precisar escapar no `sed`. Existe **sempre**, mesmo com o RCON desligado, para a senha não mudar a cada liga/desliga. `local_sensitive_file` grava a senha em `.secrets/rcon-password` com `0400`, só quando `rcon_enabled` (`count`) |
| `aws/network.tf` | `ingress` 25575/TCP de `0.0.0.0/0`, descrição "Minecraft RCON", só quando `rcon_enabled` (bloco `dynamic`) |
| `aws/locals.tf` | Passa `rcon_enabled` e `rcon_password` ao `templatefile` do setup. Com o RCON desligado, a senha vai vazia e não entra no `user_data` |
| `aws/outputs.tf` | Output `rcon_password` (`sensitive = true`), `null` com o RCON desligado |
| `scripts/setup.sh` e `scripts/setup-vanilla.sh` | Depois do restore, junto do `online-mode`: com o RCON ligado, forçam `enable-rcon=true`, `rcon.port=25575` e `rcon.password=<senha>`; desligado, forçam `enable-rcon=false` (um backup com o RCON ligado não o religa). Usam uma função `set_prop` que reaproveita o padrão grep/sed existente |
| `.gitignore` | `.secrets/` |
| `README.md` e `docs/*.md` | Porta 25575, o arquivo `.secrets/rcon-password`, o novo output, o provider `random` e o RCON na interface comum dos provedores (`provedores.md`, `novo-provedor.md`). No README, uma seção curta sobre RCON: onde está a senha, que o cliente é por conta de cada um, os riscos acima, e que a 1.10.0 do `rcon-cli` não tem build para Windows |

## Comportamento

- O primeiro `apply` com isso **recria a máquina**, porque o `user_data` muda. É seguro: o
  backup é feito no stop e restaurado na máquina nova. Depois disso, a senha fica estável
  no state.
- Trocar `rcon_enabled` **recria a máquina** (muda o `user_data`), como `instance_size`.
  A porta abre/fecha no security group sem recriá-lo. A senha é a mesma ao religar.
- A senha é forçada depois do restore. Um `server.properties` restaurado de um backup
  antigo nunca mantém uma senha velha.

## Verificação

- `terraform fmt -check` e `terraform validate` em `aws/`.
- `bash -n` nos scripts renderizados.
- Teste real (só depois da sua autorização, porque gera custo e recria a máquina):
  `terraform apply`, esperar o setup e rodar
  `rcon-cli --host <ip> --port 25575 --password "$(cat .secrets/rcon-password)" list`.

## Fica para quem implementar

A redação exata das seções de documentação.
