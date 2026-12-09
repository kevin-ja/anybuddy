# Ingestion

- **Proceso por lotes** (Corre, hace su trabajo, deja el producto y termina) que 
construye la base de datos vectorial

- En producción corre en **GitHub Actions**
- En local corre cuando quieres regenerar el índice localmente.

## Flujo del proceso.

La lógica del flujo esta plasmado en **`ingest.py`**

1. **Resuelve los inputs** (`sources.py`): Se asegura de tener el `faqs.txt` y el
   modelo de embedding a disposición.
2. **Chunking**: Divide el documento en fragmentos de hasta 500 caracteres (50 de solape)
   bajo la sgte jerarquia: párrafos → líneas → oraciones → palabras y, como último
   recurso, caracteres.
3. **Vectoriza**: pasa cada fragmento por el modelo de embedding y obtiene un
   vector por fragmento.
4. **Guarda en ChromaDB**: Genera la DB vectorial, esto es, escribe los vectores en `chroma_storage/`.
5. **Publica el output** (`sinks.py`): en local lo deja en `chroma_storage/`; en
   producción comprime esa carpeta a `.tar.gz` y la sube a S3 (el entregable final,
   que `deploy-db-vector.yml` instala en el EC2 para que Chroma lo sirva).


```
   INPUTS                       INGESTION PROCCESS               OUTPUT (SINK)
┌──────────────┐
│  faqs.txt    │──┐
│ (documentos) │  │         ┌────────────────────┐    ┌─────────────────┐   ┌──────────────┐
└──────────────┘  ├────────▶│ 1. chunking text   │───▶│ chroma_storage  │──▶│ S3 (.tar.gz)  │
┌──────────────┐  │         │ 2. vectoriza       │    │   (Vector DB)   │   │ solo en prod  │
│ modelo de    │──┘         │ 3. guarda          │    └─────────────────┘   └──────────────┘
│ embedding    │            └────────────────────┘      (ingest.py)           (sinks.py)
└──────────────┘                                         siempre local         prod: sube
```


## Environments

Una sola variable manda: **`APP_ENV`** (en `config.py`).

| Recurso | `APP_ENV=local` | `APP_ENV=production` |
|---|---|---|
| **modelo de embedding** | se baja del **GitHub Release** *[^1]* | igual |
| **faqs.txt** | se lee **del disco**, del repo *[^2]* | igual: viaja dentro de la imagen |
| **output (vector db)** | se construye en `chroma_storage/` y **queda local** | se construye en `chroma_storage/` y se **sube a S3** |


- *[^1]* El **modelo** es un binario fijo que no se modifica (puede reemplazarse
pero no modificarse). Su URL y su sha256 están en `packages/model_loader/manifest.py`,
así que se baja siempre del mismo lugar y se comprueba. Es **idempotente**: si ya está
en `models/` (`MODEL_CACHE_DIR`), no lo vuelve a bajar.
- *[^2]* El **`faqs.txt`** está versionado en `knowledge_base/`. Editarlo y hacer push
reconstruye la imagen y dispara una ingesta nueva.


## Estructura del directorio
```
pipelines/ingestion/
├── src/
│   ├── config.py     # toda la configuración (APP_ENV, rutas, bucket de salida)
│   ├── sources.py    # SOURCE: deja los inputs listos en disco
│   ├── sinks.py      # SINK: comprime la DB vectorial y la sube a AWS S3 (solo prod)
│   ├── utils.py      # compresión .tar.gz: compress_dir
│   ├── ingest.py     # el pipeline: trocea, vectoriza, guarda y publica
│   ├── requirements.txt # todas las dependencias, con versión fija (sale del .in)
│   └── requirements.in # solo las dependencias directas
├── knowledge_base/   # INPUT: faqs.txt, versionado en git
├── models/           # cache del modelo de embedding (MODEL_CACHE_DIR) - (gitignored) [^3]
├── chroma_storage/   # ARTIFACT: local: base vectorial - (gitignored: no versionado) [^3]
├── run_local.sh      # build + ingesta en local, con el índice montado en el host
└── .env              # SECRETS : secretos/config - (gitignored: no versionado) [^3]
```

- *[^3]* **Están en `.gitignore` a propósito.** `models/` y `chroma_storage/` se
regeneran solos (el modelo se baja del Release, la base la arma la ingesta); el
`.env` se ignora por contener secretos. No hay `.env.example` propio: la plantilla es
la sección `INGESTION` de `.env.local.example`, en la raíz del repo.


### ¿De dónde sale la descarga del modelo?

⚠️ > La lógica para descargar el modelo **no vive en este modulo**, sino que está en el paquete
compartido **`packages/model_loader`**, porque el servicio `api/` también lo
necesita. Este pipeline solo lo llama:


```python
ensure_embedding_model(cache_dir)
```

* `model_loader/manifest.py` decide **qué** modelo (URL y sha256). Lo comparte con la
api, así que las dos usan siempre el mismo;
* `model_loader` sabe **cómo** bajarlo y comprobarlo. Este pipeline solo dice en qué
carpeta dejarlo.

---

## Inputs: `sources.py`

* este submódulo pone a disposición, de forma desacoplada y agnóstica, los inputs (binarios, artefactos) que el proceso de ingestion necesita.
* concretamente los inputs son 2 elementos:
   * el modelo de embedding
   * la fuente de datos a vectorizar (`faqs.txt`)

* el OUTPUT (la base de datos vectorial, Chroma DB) NO se resuelve aquí: vive en el sink (`sinks.py`, más adelante).

* la importancia de este submódulo reside en que `ingest.py` queda **agnóstico a la infraestructura**: este submódulo hace el trabajo sucio.


### Logica de implementación

`ensure_inputs()` resuelve los dos inputs:

1. **El modelo de embedding → del GitHub Release.**
   Llama a `ensure_embedding_model(cache_dir)` (del paquete `model_loader`), que baja
   el archivo y comprueba su sha256. Es idempotente: si ya está en `models/`, no baja
   nada.

2. **El `faqs.txt` → del disco.** Viene del repo, igual en local y en producción
   (dentro de la imagen). Si no está, **falla rápido** con un mensaje claro.

   En ambos casos termina devolviendo una ruta local.


---

## Outputs: `sinks.py` (el OUTPUT):
* publica la base de datos vectorial (el output del ingestion) en un bucket S3.
* corre siempre, pero **solo sube a S3 en modo producción**:
   - **`APP_ENV=local`**: no se sube nada. La DB se queda en `chroma_storage/`, lista
   para iterar. `publish_outputs()` devuelve `None`.
   - **`APP_ENV=production`**: el `chroma_storage/` **no es el entregable final**; el
   entregable es ese índice comprimido y publicado en S3, listo para que
  `deploy-db-vector.yml` lo instale en el EC2. Devuelve la **URI `s3://`** del artefacto publicado.


## Cómo se relacionan los scripts entre sí

Los archivos de `src/` forman una cadena con responsabilidades que no se
pisan: **configurar → conseguir → procesar → publicar**.

```
config.py  ──▶  sources.py  ──▶  ingest.py  ──▶  sinks.py
(el QUÉ/DÓNDE)   (el CONSEGUIR)   (el HACER)      (el PUBLICAR)
                                       │               │  usa utils.py (.tar.gz)
                                       ▼               ▼
                                 chroma_storage/   s3://…/chroma_storage.tar.gz
```

### El rol de cada uno

| Script | Responsabilidad | Analogía |
|---|---|---|
| `config.py` | Define **qué** valores se usan: `APP_ENV`, rutas locales y el bucket de salida. No hace nada, solo declara. | La **lista de la compra** |
| `sources.py` | Usa esa config para **conseguir** los inputs y dejarlos en disco como rutas locales. | El que va al **mercado** |
| `ingest.py` | Toma esos inputs y **hace el trabajo**: trocea, vectoriza y guarda en ChromaDB. | El que **cocina** |
| `sinks.py` | Toma el output local, lo **comprime y publica** en S3 (se apoya en `utils.py`). | El que **empaqueta y envía** |

### El flujo, paso a paso

1. **`ingest.py` arranca** y lo primero que hace es importar `settings` desde
   `config.py` (lee tu `.env`) y llamar a `ensure_inputs(settings)` de `sources.py`.
2. **`sources.py` lee de `config.py`** qué rutas usar y deja listos el `faqs.txt` y
   el modelo. Para el modelo se apoya en el paquete
   externo **`model_loader`** (la descarga real). Devuelve un `ResolvedInputs`.
3. **`ingest.py` recibe las rutas** y ejecuta su lógica pura de procesamiento
   (chunking → embeddings → ChromaDB), escribiendo el resultado en
   `chroma_storage/` (la ruta que también salió de `config.py`).
4. **`ingest.py` llama a `publish_outputs(settings)` de `sinks.py`**: en local no
   hace nada (la DB queda en `chroma_storage/`); en producción comprime esa carpeta
   con `utils.py`, sube el `.tar.gz` a S3 y devuelve la URI.

### La dirección de las dependencias (importante)

Las flechas van en **una sola dirección**, y eso es a propósito:

- `config.py` **no importa a nadie** (es la base, solo declara).
- `sources.py` **importa `config`** y `model_loader`, pero **no importa `ingest`**.
- `sinks.py` **importa `config` y `utils`** (y `boto3` para S3), pero **no importa
  `ingest`** (también es agnóstico al pipeline).
- `utils.py` **no importa a nadie del pipeline** (compresión pura y reutilizable).
- `ingest.py` **importa `config`, `sources` y `sinks`**, pero nadie lo importa a él
  (es el punto de entrada).

Esto significa que puedes **cambiar de dónde salen los inputs** (editar
`sources.py` o un valor en `config.py`) **sin tocar la lógica de procesamiento**
de `ingest.py`, y viceversa. Cada pieza se entiende y se prueba por separado.


## como correrlo

### local: `run_local.sh` (el camino normal)

```bash
pipelines/ingestion/run_local.sh
```

Se puede lanzar desde cualquier carpeta: el script se mueve solo a la raíz del repo, que
es el contexto de build (el Dockerfile copia `pipelines/` y `packages/`). Hace tres cosas:

1. crea la carpeta del índice en el host (`pipelines/ingestion/chroma_storage`, o
   `HOST_DB_PATH` si se define);
2. construye la imagen `anybuddy-ingestion`;
3. la corre con `--env-file pipelines/ingestion/.env` y esa carpeta montada en
   `/data/chroma_storage`.

El montaje es lo que importa: en `APP_ENV=local` el índice no se sube a ningún lado, así
que sin `-v` quedaría dentro del contenedor y `--rm` lo borraría al terminar.

Ojo: la carpeta del host sobrevive entre corridas y la ingesta usa `add()` con ids
`chunk_0..N`. Hay que vaciarla antes de volver a ingestar.

### a mano

Desde la raíz del repo:

```bash
docker build -f pipelines/ingestion/Dockerfile -t anybuddy-ingestion .

docker run --rm \
  --env-file pipelines/ingestion/.env \
  -v "$(pwd)/pipelines/ingestion/chroma_storage:/data/chroma_storage" \
  anybuddy-ingestion
```

- `.` es el build context (qué archivos ve Docker); `-f` dice qué Dockerfile usar.
- `--rm` borra el contenedor al terminar (es un job, no un servicio).
- `--env-file` inyecta cada línea `CLAVE=valor` del `.env`. En local no hacen falta
  credenciales de AWS: el modelo sale del GitHub Release y el `faqs.txt` del repo.

Para probar el camino de producción (sube a S3) se pisa el modo, y hacen falta
`VECTOR_DB_S3_BUCKET`, `AWS_REGION` y las credenciales de AWS en el `.env`:

```bash
docker run --rm --env-file pipelines/ingestion/.env -e APP_ENV=production anybuddy-ingestion
```

----

## Cambiar el modelo de embedding

El modelo vive en el GitHub Release `models-v1`. Para cambiarlo:

1. **Aplanar el snapshot de Hugging Face** (la `-L` copia el contenido real de los
   blobs, no los symlinks):

   ```bash
   cd models--BAAI--bge-base-en-v1.5
   cp -RL snapshots/<commit>/ /tmp/embedding_model_flat
   ls -la /tmp/embedding_model_flat   # config.json, model.safetensors, 1_Pooling/... sin symlinks
   ```

2. **Empaquetar y sacar el sha256**, desde dentro de la carpeta aplanada:

   ```bash
   cd /tmp/embedding_model_flat && tar -czf ../embedding_model.tar.gz .
   shasum -a 256 ../embedding_model.tar.gz
   ```

3. **Publicar un Release nuevo** (por ejemplo `models-v2`) con el `.tar.gz`, y
   actualizar la URL y el sha256 en `packages/model_loader/manifest.py`.

4. **Hacer push.** Reconstruye la api y la ingesta; la ingesta corre sola y arma la
   base con el modelo nuevo. Las dos tienen que cambiar juntas: una base armada con
   un modelo no sirve para preguntas convertidas con otro.

Salida de una corrida local:

```
📦 Descargando https://github.com/kevin-ja/anybuddy/releases/download/models-v1/embedding_model.tar.gz ...
📂 embedding_model listo en: /app/pipelines/ingestion/models/embedding_model-3a97fd26cb59
📖 Leyendo el knowledge base desde /app/pipelines/ingestion/knowledge_base/faqs.txt...
🧠 Ejecutando el Chunking Inteligente Nativo...
🧠 Cargando el modelo de embedding...
🧬 Generando vectores para 24 fragmentos...
🗄️ Conectando al almacenamiento local de ChromaDB...
✅ ¡Ingesta completada!
📁 output local listo en /data/chroma_storage (no se sube a S3)
```
