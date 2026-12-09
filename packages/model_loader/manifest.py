"""Que modelos usa el proyecto y de donde se bajan.

Es la unica fuente de verdad: la api y la ingesta leen de aca, asi que las dos
usan siempre el mismo modelo de embedding. Los archivos viven como assets de un
GitHub Release (son demasiado grandes para el repo) y se comprueban con su
sha256. Para cambiar un modelo: publicar un Release nuevo y actualizar aca.
"""

RELEASE_URL = "https://github.com/kevin-ja/anybuddy/releases/download/models-v1"

MODELS = {
    "embedding_model": {
        # BAAI/bge-base-en-v1.5
        "url": f"{RELEASE_URL}/embedding_model.tar.gz",
        "sha256": "3a97fd26cb59726782d60794d1c17ac908e6844e5f5e1aef0942684ef9944a18",
    },
    "reranker_model": {
        "url": f"{RELEASE_URL}/reranker_model.tar.gz",
        "sha256": "2c0d4c593d6a29d128615faa9b19992bc90a2e100ad1cf019160c94842780d3f",
    },
}
