"""
Publica el OUTPUT de la Ingestion (el SINK).

Mientras sources.py resuelve los INPUTS, este modulo publica el resultado: la vector DB se construye en disco
(chroma_storage/), se comprime a .tar.gz y se publica en S3.

ingest.py no sabe de boto3 ni de tar.gz: solo llama a publish_outputs() y toda
la logica de infraestructura vive aqui.
"""

import boto3

from src.config import Settings
from src.utils import compress_dir


def publish_outputs(settings: Settings) -> str:
    """Comprime la vector DB, la sube a S3 y devuelve la URI s3://."""
    if not settings.vector_db_path.exists():
        raise SystemExit(f"❌ no existe la vector DB en {settings.vector_db_path}")

    if not settings.vector_db_s3_bucket or not settings.aws_region:
        raise SystemExit("❌ faltan VECTOR_DB_S3_BUCKET y AWS_REGION")

    name = settings.vector_db_path.name  # p.ej. "chroma_storage"
    tar_path = settings.vector_db_path.parent / f"{name}.tar.gz"

    # normaliza el prefijo: el usuario escribe solo el nombre ("approved" o
    # "approved/" o vacio) y aqui se arma la key con UNA sola barra.
    prefix = settings.vector_db_s3_prefix.strip("/")
    key = f"{prefix}/{name}.tar.gz" if prefix else f"{name}.tar.gz"

    print(f"📦 Comprimiendo {settings.vector_db_path} → {tar_path} ...")
    compress_dir(settings.vector_db_path, tar_path)

    # Las credenciales no se pasan: boto3 las busca solo en el entorno. Hasta el
    # 19/08 salian del rol de la instancia EC2; ahora la ingesta corre en el
    # runner de GitHub y entran al contenedor por -e desde el workflow. Si esto
    # falla con NoCredentialsError, el problema esta ahi y no en la policy.
    print(f"📤 Subiendo a s3://{settings.vector_db_s3_bucket}/{key} ...")
    boto3.client("s3", region_name=settings.aws_region).upload_file(
        str(tar_path), settings.vector_db_s3_bucket, key
    )

    uri = f"s3://{settings.vector_db_s3_bucket}/{key}"
    print(f"✅ output publicado en {uri}")
    return uri
