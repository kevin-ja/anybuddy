from .manifest import MODELS
from .storage import ensure_model

MODEL_NAME = "embedding_model"

__all__ = ["ensure_embedding_model"]


def ensure_embedding_model(cache_dir):
    """Deja el modelo de embedding en ``cache_dir`` y devuelve su carpeta.

    El origen y el sha256 salen de manifest.py: la api y la ingesta usan siempre
    el mismo modelo.
    """
    return ensure_model(cache_dir, name=MODEL_NAME, **MODELS[MODEL_NAME])
