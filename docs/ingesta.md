# Sistema de Ingesta

Convierte el reglamento de la academia (`faqs.txt`) en una base de datos vectorial de Chroma, donde el bot busca los
fragmentos que responden cada pregunta. Sigue estos pasos:

```
1. Lee el faqs.txt y carga el modelo de embedding
        ↓
2. Parte el texto en fragmentos de hasta 500 caracteres
        ↓
3. Convierte cada fragmento en un vector con el modelo
        ↓
4. Guarda fragmentos y vectores en la base de Chroma
        ↓
5. Comprime la base y la publica en S3
```

**Inputs:**
- `faqs.txt`, versionado en el repo (`pipelines/ingestion/knowledge_base/`).
- El modelo de embedding, del GitHub Release `models-v1`.

**Output:** la base de datos vectorial comprimida, en el bucket de artefactos de S3 (`vector_db/chroma_storage.tar.gz`).


## 1. Componentes

| Componente | Qué es |
|---|---|
| **Fuente de conocimiento** | El `faqs.txt` con el reglamento de la academia, versionado en el repo (`pipelines/ingestion/knowledge_base/`) |
| **Procesador de ingesta** | El código que arma la base: `sources.py` → `ingest.py` → `sinks.py` (`pipelines/ingestion/src/`). Usa el modelo de embedding `BAAI/bge-base-en-v1.5`, el mismo que la api |
| **Almacén de la base de datos vectorial** | La base de Chroma comprimida (`vector_db/chroma_storage.tar.gz`) |

### 1.1. Recursos asignados a cada componente

| Componente | Recursos |
|---|---|
| **Fuente de conocimiento** | 1. El repo de GitHub. Viaja dentro de la imagen `anybuddy-ingestion` |
| **Procesador de ingesta** | 1. Imagen Docker en ECR `anybuddy-ingestion` (*scan on push*, conserva las 10 más recientes). La construye `build-ingest.yml`<br>2. Runner `ubuntu-latest` de GitHub, donde corre la imagen con `ingest.yml` (no es AWS: gratis porque el repo es público)<br>3. IAM: rol `anybuddy-gha-build`, asumido por OIDC, con las políticas `anybuddy-gha-build-ecr` (*push* a ECR) y `anybuddy-gha-deploy` (escribir `vector_db/`)<br>4. GitHub: secret `ENV_PROD` (la configuración) y variable `AWS_ROLE_ARN`<br>5. GitHub Release `models-v1`: `embedding_model.tar.gz`, el modelo de embedding que usa |
| **Almacén de la base de datos vectorial** | 1. S3 `<project>-artifacts-<account_id>/vector_db/` |

El bucket de artefactos lo crea Terraform (`modules/storage`), con versionado. Su nombre lleva el id de la cuenta de AWS
para no chocar con el de otra cuenta.

## 2. Función de cada componente

| Componente | Función |
|---|---|
| **Fuente de conocimiento** | Entrega el texto con el que se arma la base de datos vectorial. Es la única fuente de verdad y está versionado en git: cada cambio queda en el historial y dispara una ingesta nueva. |
| **Procesador de ingesta** | Recibe el `faqs.txt`, parte el texto, convierte cada fragmento en un vector con el modelo de embedding, arma la base y la publica. El modelo lo baja del GitHub Release en cada corrida y comprueba su sha256. Es un binario fijo: se reemplaza, nunca se modifica, y tiene que ser el mismo que usa la api para convertir las preguntas, o las búsquedas no encuentran nada con sentido. Por eso los dos lo leen del mismo lugar, `packages/model_loader/manifest.py`. |
| **Almacén de la base de datos vectorial** | Guarda la última base publicada. Es el buzón entre los dos sistemas: la ingesta escribe ahí y el servicio la baja al disco del EC2. |

## 3. Relación entre los componentes

1. El **procesador de ingesta** (contenedor en el runner de GitHub Actions) lee el `faqs.txt` de la **fuente de conocimiento**, que viene dentro de la imagen, y baja el modelo de embedding del GitHub Release.
2. Con eso arma la base de datos vectorial dentro del contenedor: fragmentos, embeddings y colección de Chroma.
3. La comprime y la publica en el **almacén de la base de datos vectorial** (S3 `vector_db/`), reemplazando la anterior.
4. Ahí termina la ingesta. Llevar la base al EC2 es trabajo del [servicio](service.md) (`deploy-db-vector.yml`).

```mermaid
%%{init: {"themeVariables": {"fontSize": "20px", "signalColor": "#000000", "signalTextColor": "#000000", "sequenceNumberColor": "#ffffff"}, "sequence": {"messageFontSize": 20, "noteFontSize": 20, "actorFontSize": 20}}}%%
sequenceDiagram
    autonumber
    participant FC as Fuente de conocimiento<br/>(faqs.txt del repo, dentro de la imagen)
    participant PI as Procesador de ingesta<br/>(contenedor en el runner de GitHub Actions)
    participant AB as Almacén de la base de datos vectorial<br/>(S3 vector_db/)

    Note over PI: ingest.yml corre la imagen anybuddy-ingestion una vez y la descarta al terminar

    rect rgb(235,245,255)
    Note over FC,PI: Inputs (sources.py)
    PI->>PI: baja el modelo de embedding del GitHub Release y comprueba su sha256 (si no está ya en MODEL_CACHE_DIR)
    PI->>FC: lee el faqs.txt
    FC-->>PI: faqs.txt
    end

    rect rgb(235,255,235)
    Note over PI: Proceso (ingest.py)
    PI->>PI: parte el texto en fragmentos de hasta 500 caracteres (50 de solape)
    PI->>PI: convierte cada fragmento en un embedding
    PI->>PI: crea la colección de Chroma (coseno, HNSW) y guarda fragmentos y embeddings
    end

    rect rgb(245,240,255)
    Note over PI,AB: Publicación (sinks.py)
    PI->>PI: comprime chroma_storage/ en chroma_storage.tar.gz
    PI->>AB: sube chroma_storage.tar.gz (reemplaza el anterior)
    end

    Note over AB: Después, deploy-db-vector.yml (servicio) la baja al EC2
```


## 4. Pipeline de Ingesta

### 4.1. Cómo está construido el pipeline

Hay **dos niveles**:

**1. Workflows de GitHub Actions: la orquestación (es código)**

Son dos, y están separados a propósito: `build-ingest.yml` construye la imagen y `ingest.yml` la ejecuta. Construir no
ejecuta nada: **una imagen nueva es una receta nueva, no un plato cocinado.** La base de datos vectorial solo cambia
cuando la imagen corre.

**2. El proceso de ingesta: el trabajo (es código, dentro de la imagen)**

`src/ingest.py` es el punto de entrada y no sabe nada de infraestructura. Pide los inputs a `sources.py`, hace el trabajo
y entrega el resultado a `sinks.py`. Solo `sinks.py` sabe de S3; `ingest.py`, no.

**Qué es código y qué es artefacto**

| Pieza | Tipo | Dónde vive |
|---|---|---|
| Orquestación | Código | `.github/workflows/build-ingest.yml` e `ingest.yml` |
| Configuración (bucket de salida, HNSW) | Código, leído de variables de entorno | `src/config.py` |
| Conseguir los inputs | Código | `src/sources.py` |
| Chunking, embeddings y armado de la base de datos vectorial | Código | `src/ingest.py` |
| Comprimir y publicar | Código | `src/sinks.py`, `src/utils.py` |
| Descarga de modelos y su manifiesto (URL y sha256) | Código compartido con la api | `packages/model_loader/` |
| `faqs.txt` | Datos versionados | `pipelines/ingestion/knowledge_base/` |
| Imagen de ingesta | Artefacto `anybuddy-ingestion:<sha>` y `:latest` | ECR |
| Modelo de embedding | Artefacto (no lo produce este proyecto) | GitHub Release `models-v1` |
| Base de datos vectorial | Artefacto `chroma_storage.tar.gz` | S3 `vector_db/` |

**Puntos clave**

- Cambiar el `faqs.txt` es un push como cualquier otro: reconstruye la imagen (solo la última capa) y la ingesta corre
  sola. Cada imagen lleva el código y el `faqs.txt` del mismo commit.
- El tamaño de los fragmentos (500 caracteres, 50 de solape) está fijo en `ingest.py`. Los parámetros del índice HNSW
  salen de variables de entorno, pero Chroma los graba al crear la colección: cambiarlos no afecta a una ya creada.
- La api tiene que usar el mismo modelo de embedding y la misma versión de `chromadb` (`1.5.9`, como el servidor
  `chromadb/chroma:1.5.9`). El modelo lo garantiza `model_loader/manifest.py`, que las dos leen. La versión de
  `chromadb` se garantiza a mano: los dos `requirements.txt` fijan la misma. No hay una ficha que viaje con la base de datos vectorial y la
  compruebe.

### 4.2. ingest.py (contenedor en el runner)

1. **Inputs** (`sources.py`): baja el modelo de embedding del GitHub Release con `model_loader` y comprueba su sha256. Si
   ya está en `MODEL_CACHE_DIR`, no lo vuelve a bajar. El `faqs.txt` se lee del disco:
   viene del repo, dentro de la imagen. Si no está, se detiene con un mensaje claro.
2. **Lectura:** carga el `faqs.txt` entero como texto.
3. **Chunking** (partir el texto): lo divide en fragmentos de hasta 500 caracteres sin cortar palabras. Prueba en orden
   párrafos, líneas, oraciones y palabras; solo si nada sirve, corta por caracteres. Cada fragmento arrastra los últimos
   ~50 caracteres del anterior (*overlap*), para que una idea partida en dos no se pierda.
4. **Embeddings** (texto → vector): pasa **todos** los fragmentos por el modelo de una vez. El pico de memoria crece con
   el tamaño del `faqs.txt`.
5. **Base de datos vectorial:** crea la colección `CHROMA_COLLECTION_NAME` (por defecto `reglamento_anyone_ai`) en `/data/chroma_storage`,
   con similitud coseno y los parámetros HNSW de `config.py`, y agrega cada fragmento con su vector y un id `chunk_<n>`.
   Usa `add()` y no `upsert()`: funciona porque la carpeta arranca vacía.
6. **Publicación** (`sinks.py`): comprime la carpeta como `chroma_storage.tar.gz`, con `chroma_storage/`
   como carpeta raíz, y la sube a `s3://<VECTOR_DB_S3_BUCKET>/<VECTOR_DB_S3_PREFIX>/`. Sin `VECTOR_DB_S3_BUCKET` se
   detiene.


## 5. Setup

El setup (`setup/`, lo lanza el `Makefile`) levanta la ingesta desde una cuenta de AWS vacía. Lee un solo archivo,
`.env` (plantilla: `.env.example`), con la cuenta, el repo de GitHub y los tres secretos.

**Lógica:** corre los pasos en orden. Cada paso primero revisa y solo cambia lo que falta, así que se puede repetir
sin riesgo: si se corta, al volver a correrlo sigue desde donde quedó. Antes de tocar AWS muestra lo que va a hacer y
pide confirmación.

**Qué hace `make ingest-create`** (solo la infra; no corre la ingesta):

1. Revisa las herramientas (git, Terraform, AWS CLI, GitHub CLI, jq, curl) e instala con Homebrew las que falten.
2. Abre las sesiones de AWS (SSO, en el navegador) y de GitHub.
3. Crea la base compartida con el servicio: el bucket del estado de Terraform y el acceso de GitHub a AWS (OIDC).
4. Crea la infra de la ingesta con Terraform: el bucket de artefactos, el repo de ECR y el rol de GitHub.
5. Sube a GitHub las variables y el secreto `ENV_PROD`.

**Qué hace `make ingest-run`:** produce la base. Si la imagen no está al día, la construye (`build-ingest.yml`) y
GitHub encadena la ingesta (`ingest.yml`); si está al día, lanza la ingesta directo. Espera a que la base quede en S3.

Orden: `make ingest-create` → `make ingest-run` → `make ingest-test`.

**Comandos:**

| Comando | Qué hace |
|---|---|
| `make ingest-create` | Crea lo que falte (los 5 pasos) |
| `make ingest-check` | Solo lee: qué está listo y qué falta |
| `make ingest-test` | Revisa la última ingesta y que la base de S3 esté al día y se abra |
| `make ingest-run` | Construye la imagen si hace falta y corre la ingesta |
| `make ingest-destroy` | Borra la infra de la ingesta; nunca la base compartida ni el servicio |
