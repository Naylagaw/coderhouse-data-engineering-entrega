"""Envía eventos simulados a Kinesis y muestra cuántos cayeron en cada shard."""

import argparse
import json
import os
import random
import time
import uuid
from collections import Counter
from datetime import datetime, timezone

import boto3

MAX_INTENTOS = 5


def crear_cliente(servicio):
    """Único lugar donde se configura la conexión (LocalStack por defecto)."""
    return boto3.client(
        servicio,
        endpoint_url=os.getenv("AWS_ENDPOINT_URL", "http://localhost:4566"),
        region_name="us-east-1",
        aws_access_key_id="test",
        aws_secret_access_key="test",
    )


def crear_registro():
    user_id = str(uuid.uuid4())
    evento = {
        "event_id": str(uuid.uuid4()),
        "user_id": user_id,
        "event_type": random.choice(["click", "view", "purchase"]),
        "timestamp": datetime.now(timezone.utc).isoformat(),
    }
    return {
        # El salto de línea separa los eventos dentro del archivo que arma Firehose.
        "Data": (json.dumps(evento) + "\n").encode("utf-8"),
        # Clave variable: reparte los registros y evita un hot shard.
        "PartitionKey": user_id,
    }


def enviar(cliente, stream, registros):
    """Envía con put_records (máximo 500 por llamada) y reintenta solo los fallidos."""
    por_shard = Counter()
    pendientes = registros
    for intento in range(MAX_INTENTOS):
        respuesta = cliente.put_records(StreamName=stream, Records=pendientes)
        fallidos = []
        for registro, resultado in zip(pendientes, respuesta["Records"]):
            if "ErrorCode" in resultado:
                fallidos.append(registro)
            else:
                por_shard[resultado["ShardId"]] += 1
        if not fallidos:
            return por_shard
        pendientes = fallidos
        time.sleep(2**intento * 0.1)
    raise RuntimeError(f"Quedaron {len(pendientes)} registros sin enviar")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--stream", default="pulso-dev-eventos")
    parser.add_argument("--cantidad", type=int, default=100, choices=range(1, 501), metavar="1-500")
    args = parser.parse_args()

    registros = [crear_registro() for _ in range(args.cantidad)]
    por_shard = enviar(crear_cliente("kinesis"), args.stream, registros)

    total = sum(por_shard.values())
    print("| ShardId | Registros | Porcentaje |")
    print("|---|---:|---:|")
    for shard, cantidad in sorted(por_shard.items()):
        print(f"| {shard} | {cantidad} | {cantidad / total:.0%} |")
    print(f"| **Total** | **{total}** | **100%** |")


if __name__ == "__main__":
    main()
