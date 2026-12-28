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

## Pre-entrega 2: ingesta en tiempo real

El productor en Python envía eventos a Kinesis Data Streams. Firehose los lee del stream y los guarda sin transformar en la capa `bronze` del data lake.

```text
producer.py -> Kinesis (pulso-dev-eventos) -> Firehose (pulso-dev-eventos-a-bronze) -> s3://pulso-dev-bronze/ingesta/
```

El módulo [`modules/kinesis`](modules/kinesis) crea:

- El stream, en modo `PROVISIONED` y cifrado con KMS.
- El delivery stream de Firehose, con un buffer de 5 MB o 60 segundos.
- El rol IAM de Firehose, que puede leer el stream, escribir en `bronze` y registrar logs en CloudWatch.
- Dos alarmas de CloudWatch, para `ReadProvisionedThroughputExceeded` y `WriteProvisionedThroughputExceeded`. Se activan si Kinesis rechaza al menos una operación en un minuto.

### Cálculo de shards

Cada shard admite hasta 1 MB/s o 1.000 registros/s de entrada, lo que se alcance primero. Para un throughput hipotético de 2 MB/s:

```text
2 MB/s / 1 MB/s por shard = 2 shards
```

El módulo hace esta cuenta a partir de `ingest_mb_per_second` y nunca usa menos de 2 shards. El cálculo cubre justo los 2 MB/s, sin margen para picos.

### Prueba 1: 100 registros con el productor

Desde la raíz del repositorio, con la infraestructura desplegada:

```bash
python3 -m venv .venv
.venv/bin/pip install -r producer/requirements.txt
.venv/bin/python producer/producer.py
```

El productor cuenta los `ShardId` que devuelve `put_records`:

| ShardId | Registros | Porcentaje |
|---|---:|---:|
| shardId-000000000000 | 48 | 48% |
| shardId-000000000001 | 52 | 52% |
| **Total** | **100** | **100%** |

La partition key es el `user_id`, un UUID distinto en cada evento. Por eso la carga se reparte entre los dos shards y no se forma un hot shard. Las claves son aleatorias, así que los números cambian un poco en cada ejecución.

### Prueba 2: un evento con AWS CLI

```bash
aws --endpoint-url=http://localhost:4566 kinesis put-record \
  --stream-name pulso-dev-eventos \
  --partition-key usuario-123 \
  --cli-binary-format raw-in-base64-out \
  --data '{"event_id":"prueba-1","user_id":"usuario-123","event_type":"click"}'
```

Respuesta:

```json
{
    "ShardId": "shardId-000000000001",
    "SequenceNumber": "49681554192364998616238734011557447190531006345775153170",
    "EncryptionType": "KMS"
}
```

### Archivos generados por Firehose

```bash
aws --endpoint-url=http://localhost:4566 s3 ls s3://pulso-dev-bronze/ingesta/ --recursive
```

```text
2026-12-27 21:29:59       9199 ingesta/year=!{timestamp:yyyy}/month=!{timestamp:MM}/day=!{timestamp:dd}/2026/12/28/00/pulso-dev-eventos-a-bronze-2026-12-28-00-29-59-4ed28572-f040-4d26-93ce-a17f80ee461b
2026-12-27 21:30:00       8478 ingesta/year=!{timestamp:yyyy}/month=!{timestamp:MM}/day=!{timestamp:dd}/2026/12/28/00/pulso-dev-eventos-a-bronze-2026-12-28-00-30-00-6ad39016-b7f0-45e9-91d5-c523aedec989
2026-12-27 21:30:49         68 ingesta/year=!{timestamp:yyyy}/month=!{timestamp:MM}/day=!{timestamp:dd}/2026/12/28/00/pulso-dev-eventos-a-bronze-2026-12-28-00-30-49-99b2875a-6090-4a53-a34f-9c3e77e957bf
```

Los archivos contienen 52, 48 y 1 eventos, en ese orden. Los 101 eventos enviados en las dos pruebas llegaron a S3.

### Diferencias entre LocalStack y AWS

- **Prefijo:** esta versión de LocalStack no reemplaza las expresiones `!{timestamp:...}` y agrega su propia ruta `2026/12/28/00/`. En AWS, el prefijo quedaría como `ingesta/year=2026/month=12/day=28/`.
- **Buffer:** los archivos del productor aparecieron unos 3 segundos después del envío, sin esperar los 60 segundos configurados.
- **Horario:** la primera columna de `s3 ls` está en hora local (UTC-3). La ruta y el nombre del archivo usan UTC, por eso figuran con fecha del 28.
