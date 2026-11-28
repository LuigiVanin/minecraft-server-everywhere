# How to

```
> terraform init
> terraform plan

> terraform apply
> terraform destroy
```

This project creates a EC2 instance responsible to host the Minecraft server, it has a public port for ssh usage and for the minecraft server(Port 25565).

To connect to the instance after the `terraform apply` you can use the ssh command:

```bash
> ssh -i ./.ssh/minecraft-server-key.pem ubuntu@<PUBLIC_EC2_IP>
```

## Memória da JVM por tipo de instância

O tipo da máquina é escolhido pela variável `instance_type` (ex.: `terraform apply -var instance_type=t3.small`).
A memória da JVM de cada tipo fica em `local.jvm_memory` no `main.tf`; só os tipos dessa tabela são aceitos.

| Tipo        | vCPU | RAM    | `-Xms` | `-Xmx` | Observação                                    |
| ----------- | ---- | ------ | ------ | ------ | --------------------------------------------- |
| `t3.micro`  | 2    | 1 GiB  | 512M   | 640M   | Depende do swap de 2G; 1–3 jogadores, no máximo |
| `t3.small`  | 2    | 2 GiB  | 1G     | 1400M  | Poucos jogadores, sem muitos plugins          |
| `t3.medium` | 2    | 4 GiB  | 2G     | 3G     |                                               |
| `t3.large`  | 2    | 8 GiB  | 4G     | 6G     |                                               |
| `t3.xlarge` | 4    | 16 GiB | 8G     | 12G    |                                               |

O `-Xmx` é só o heap. O processo Java usa mais memória que isso (metaspace, threads,
buffers, GC — algo como 300 MB a 25% do heap), e o Ubuntu precisa de ~300–400 MB.
Por isso o `-Xmx` fica bem abaixo da RAM total. Se o processo passar da RAM, o kernel
mata o Java (OOM killer) ou o servidor começa a usar swap e trava.

> Mudar o `instance_type` muda o `user_data` e, com `user_data_replace_on_change`,
> **recria a instância**: o mundo é salvo no S3 quando a máquina antiga desliga e
> restaurado na nova.

Before anything run this command to wait all the [./scripts/setup.sh](scripts/setup.sh) (PaperMC, default) or [./scripts/setup-vanilla.sh](scripts/setup-vanilla.sh) (vanilla) to finish its processes

```bash
> cloud-init status --wait
```

Inside the machine via SSH run those command to check if the minecraft server is running fine:

```bash
# Confirme se o script de inicialização (user_data) já terminou
> cloud-init status

# Verifique o status do serviço do Minecraft
> sudo systemctl status minecraft

# Confirme se a porta 25565 está aberta e escutando
> ss -tulpn | grep 25565
```

Para acessar o console do nosso servidor minecraft temos o seguinte comando:

```bash
> screen -r minecraft
```