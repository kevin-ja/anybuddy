# Model Loader

Contiene la lógica de **qué** modelos usa el proyecto y **cómo** bajarlos. Lo usan la
api (embedding y reranker) y la ingesta (embedding).

Sus características son:
- **Una sola fuente de verdad** (`manifest.py`): la URL y el sha256 de cada modelo. Como
  la api y la ingesta leen de acá, las dos usan siempre el mismo modelo de embedding.
- **Reproducible**: los modelos viven como assets del GitHub Release `models-v1` y se
  comprueban con su sha256. Si el archivo no coincide, falla sin tocar el cache.
- **Cache por versión**: la carpeta lleva el inicio del sha256 en el nombre
  (`embedding_model-3a97fd26cb59`). Si cambia el modelo en `manifest.py`, se baja el
  nuevo y se borra el viejo, sin tocar el volumen a mano.
- **Paquete instalable**: cualquier servicio lo importa limpio
  (`from model_loader.embedding import ...`) sin pelearse con rutas relativas ni `sys.path`.

El servicio que lo usa solo decide **dónde** dejar los modelos:

```python
ensure_embedding_model(cache_dir)
ensure_reranker_model(cache_dir)
```

Para cambiar un modelo, ver "Cambiar el modelo de embedding" en
[`pipelines/ingestion/README.md`](../../pipelines/ingestion/README.md).
