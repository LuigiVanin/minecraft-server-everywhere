# A conta e as credenciais vêm da AWS CLI de quem roda o Terraform (cadeia padrão
# de credenciais: AWS_PROFILE, AWS_ACCESS_KEY_ID/..., ou o profile "default").
# Confira a conta antes do apply com: aws sts get-caller-identity
provider "aws" {
  region = "us-east-1"
}
