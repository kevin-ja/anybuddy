"""
Resuelve los INPUTS de la ingesta y los deja listos en disco:
- faqs.txt: versionado en el repo, viaja dentro de la imagen.
- modelo de embedding: se baja del GitHub Release fijado en model_loader.

Los dos son iguales en local y en production. El OUTPUT (la vector DB) no vive
aqui: lo publica sinks.py.
"""

from dataclasses import dataclass
from pathlib import Path

from model_loader.embedding import ensure_embedding_model
from src.config import Settings


@dataclass(frozen=True)
class ResolvedInputs:
    knowledge_path: Path
    model_ref: str


def ensure_inputs(settings: Settings) -> ResolvedInputs:
    model_dir = ensure_embedding_model(settings.model_cache_dir)

    if not settings.knowledge_path.exists():
        raise SystemExit(
            f"❌ knowledge base no encontrado en {settings.knowledge_path}\n"
            f"   deberia venir del repo (pipelines/ingestion/knowledge_base/faqs.txt)."
        )

    return ResolvedInputs(
        knowledge_path=settings.knowledge_path,
        model_ref=str(model_dir),
    )
