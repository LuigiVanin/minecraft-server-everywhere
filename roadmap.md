# Roadmap

Melhorias que não são necessárias agora, mas valem para o futuro do projeto.

## Versionamento do bucket S3

Hoje o `backup.sh` sobrescreve os arquivos em `s3://<bucket>/backup/`. Se um backup
for feito com o mundo corrompido, o backup bom anterior é perdido.

- Ativar `aws_s3_bucket_versioning` no bucket.
- Adicionar uma `aws_s3_bucket_lifecycle_configuration` expirando versões antigas
  (ex.: `noncurrent_version_expiration` de 7–14 dias) para o custo não crescer sem limite.
- Com o versionamento ativo, avaliar `--delete` no `aws s3 sync` do backup, para que
  arquivos apagados no servidor (plugins removidos, etc.) também saiam do S3 sem risco
  de perder dados.

## Restringir o acesso SSH

O security group libera a porta 22 para `0.0.0.0/0`.

- Criar uma variável (ex.: `ssh_allowed_cidr`) e liberar o SSH só para o seu IP (`x.x.x.x/32`).
- Alternativa: remover a porta 22 e acessar via AWS Systems Manager Session Manager,
  que só precisa da policy `AmazonSSMManagedInstanceCore` na role da instância.
