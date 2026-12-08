from .manifest import MODELS
from .storage import ensure_model

MODEL_NAME = "reranker_model"

__all__ = ["ensure_reranker_model"]


def ensure_reranker_model(cache_dir):
    """Deja el reranker en ``cache_dir`` y devuelve su carpeta. Lo usa la api."""
    return ensure_model(cache_dir, name=MODEL_NAME, **MODELS[MODEL_NAME])
