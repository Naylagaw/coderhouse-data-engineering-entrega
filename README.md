# Pulso · Pre-entrega 1

Infraestructura base del entorno `dev` de Pulso. Se despliega en LocalStack desde WSL, sin una cuenta de AWS.

## Qué se crea

- Una VPC con dos subredes privadas en zonas distintas y un endpoint de S3 conectado a su tabla de rutas.
- Tres buckets de datos (`bronze`, `silver` y `gold`) y dos roles IAM. El de procesamiento accede solo a `eventos/` en `silver`. El de auditoría consulta la configuración del bucket y del rol de procesamiento.
- Un bucket S3 cifrado para guardar el estado de Terraform y una tabla DynamoDB que evita cambios simultáneos sobre ese estado.

## Requisitos

Docker con Compose, AWS CLI, Terraform 1.11 o posterior con soporte para `dynamodb_table`, `tflocal` (paquete `terraform-local`) y un token de LocalStack.

## Cómo desplegar

### 1. Levantar LocalStack

Desde la raíz del repositorio, ingresá tu token cuando la terminal te lo pida. El token queda en la sesión.

```bash
read -rs -p 'Token de LocalStack: ' LOCALSTACK_AUTH_TOKEN
echo
export LOCALSTACK_AUTH_TOKEN
export AWS_ACCESS_KEY_ID=test AWS_SECRET_ACCESS_KEY=test AWS_DEFAULT_REGION=us-east-1
docker compose up -d
curl -fsS http://localhost:4566/_localstack/health
```

El Compose también levanta PostgreSQL y Flink.

### 2. Preparar el estado de Terraform

En un LocalStack nuevo, creá primero el bucket con `bootstrap/` y luego la tabla con AWS CLI.

```bash
cd bootstrap
tflocal init
tflocal apply
cd ..

aws --endpoint-url=http://localhost:4566 dynamodb create-table \
  --table-name pulso-tflock-dev \
  --attribute-definitions AttributeName=LockID,AttributeType=S \
  --key-schema AttributeName=LockID,KeyType=HASH \
  --billing-mode PAY_PER_REQUEST
```

### 3. Desplegar `dev`

```bash
cd environments/dev
tflocal init
tflocal validate
tflocal plan -no-color -out=dev.tfplan
tflocal apply -no-color dev.tfplan
tflocal output
```

Revisá la salida de `plan` antes de ejecutar `apply`. Los outputs muestran los IDs de la red y los ARN de los roles IAM.

## Cómo verificar el endpoint

```bash
aws --endpoint-url=http://localhost:4566 ec2 describe-vpc-endpoints
```

Buscá un endpoint de tipo `Gateway` para `com.amazonaws.us-east-1.s3` y revisá `RouteTableIds`. Las salidas del plan, el apply y esta verificación están en [PLAN_OUTPUT.md](PLAN_OUTPUT.md).
