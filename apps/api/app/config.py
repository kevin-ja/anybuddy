from pathlib import Path
from pydantic import Field
from pydantic_settings import BaseSettings, SettingsConfigDict


class Settings(BaseSettings):

    # app/agent/tools.py ------------------------------------------------------
    openai_api_key: str = Field(alias="OPENAI_API_KEY")
    chroma_host: str = Field(alias="CHROMA_HOST")
    chroma_port: int = Field(alias="CHROMA_PORT")

    chroma_collection_name: str = Field(
        alias="CHROMA_COLLECTION_NAME", default="reglamento_anyone_ai"
    )
    reranker_best_n_chunks: int = Field(alias="RERANKER_BEST_N_CHUNKS", default=2)

    # model loader ------------------------------------------------------------
    # carpeta de los modelos dentro del contenedor (volumen models_cache)
    models_cache_dir: Path = Field(alias="MODELS_CACHE_DIR", default=Path("/models"))


settings = Settings()
