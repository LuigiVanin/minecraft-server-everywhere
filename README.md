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
> ssh -i ./.ssh/minecraft-server-key.pem <ubuntu@PUBLIC_EC2_IP>
```