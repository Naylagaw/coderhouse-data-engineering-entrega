# Pulso · Infraestructura base

Entorno `dev` de Pulso, una plataforma de datos de ejemplo. Corre en LocalStack desde WSL, sin una cuenta de AWS.

## Qué crea

- Una VPC con dos subredes privadas en zonas distintas. Las dos usan una tabla de rutas conectada a un S3 Gateway Endpoint.
- Tres buckets de datos (`bronze`, `silver` y `gold`). El rol de procesamiento puede listar, leer y escribir dentro de `eventos/` en `silver`. El rol de auditoría usa la política `SecurityAudit`.
- Un bucket S3 cifrado para guardar el estado de Terraform. El bloqueo usa un archivo en S3 (`use_lockfile`).

## Cómo levantarlo

Necesitás Docker con Compose, Terraform 1.11 o posterior, AWS CLI y un token de LocalStack. Desde la raíz del proyecto, ejecutá en Bash:

```bash
read -rs -p 'Token de LocalStack: ' LOCALSTACK_AUTH_TOKEN
echo
export LOCALSTACK_AUTH_TOKEN
docker compose up -d
curl -fsS http://localhost:4566/_localstack/health
```

En un LocalStack nuevo, prepará primero el bucket del estado:

```bash
cd bootstrap
terraform init
terraform apply
```

Después inicializá `dev` y revisá el plan antes de ejecutar `apply`:

```bash
cd ../environments/dev
terraform init
terraform validate
terraform plan -no-color -out=dev.tfplan
terraform apply -no-color dev.tfplan
terraform output
```

## Cómo verificarlo

```bash
AWS_ACCESS_KEY_ID=test AWS_SECRET_ACCESS_KEY=test \
  aws --endpoint-url=http://localhost:4566 --region us-east-1 ec2 describe-vpc-endpoints
```

Buscá un endpoint de tipo `Gateway` para `com.amazonaws.us-east-1.s3`. El plan, el despliegue y las comprobaciones están en [PLAN_OUTPUT.md](PLAN_OUTPUT.md).
