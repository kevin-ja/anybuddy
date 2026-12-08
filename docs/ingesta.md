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
- `faqs.txt`, de S3 (`knowledge_base/`).
- El modelo de embedding, de S3 (`models/`).

**Output:** la base de datos vectorial comprimida, en S3 (`vector_db/chroma_storage.tar.gz`).


## 1. Componentes

| Componente | Qué es |
|---|---|
| **Fuente de conocimiento** | El `faqs.txt` con el reglamento de la academia (`knowledge_base/`). Lo sube una persona |
| **Procesador de ingesta** | El código que arma la base: `sources.py` → `ingest.py` → `sinks.py` (`pipelines/ingestion/src/`). Usa el modelo de embedding `BAAI/bge-base-en-v1.5`, el mismo que la api |
| **Almacén de la base de datos vectorial** | La base de Chroma comprimida (`vector_db/chroma_storage.tar.gz`) |

### 1.1. Recursos asignados a cada componente

| Componente | Recursos |
|---|---|
| **Fuente de conocimiento** | 1. S3 `anybuddy-artifacts/knowledge_base/faqs.txt` |
| **Procesador de ingesta** | 1. Imagen Docker en ECR `anybuddy-ingestion` (*scan on push*, conserva las 10 más recientes). La construye `build-ingest.yml`<br>2. Runner `ubuntu-latest` de GitHub, donde corre la imagen con `ingest.yml` (no es AWS: gratis porque el repo es público)<br>3. IAM: rol `anybuddy-gha-build`, asumido por OIDC, con las políticas `anybuddy-gha-build-ecr` (*push* a ECR) y `anybuddy-gha-deploy` (leer `knowledge_base/` y `models/`, escribir `vector_db/`)<br>4. GitHub: secret `ENV_PROD` (la configuración) y variable `AWS_ROLE_ARN`<br>5. S3 `anybuddy-artifacts/models/embedding_model.tar.gz` (el modelo de embedding que usa) |
| **Almacén de la base de datos vectorial** | 1. S3 `anybuddy-artifacts/vector_db/` |

El bucket `anybuddy-artifacts` **no lo crea Terraform**: es el mismo que guarda su estado, y se creó a mano.

## 2. Función de cada componente

| Componente | Función |
|---|---|
| **Fuente de conocimiento** | Entrega el texto con el que se arma la base de datos vectorial. Es la única fuente de verdad: la copia local de `pipelines/ingestion/knowledge_base/` sirve para trabajar y no se versiona en git. |
| **Procesador de ingesta** | Recibe el `faqs.txt`, parte el texto, convierte cada fragmento en un vector con el modelo de embedding, arma la base y la publica. No guarda datos: el `faqs.txt` y el modelo los baja de S3 en cada corrida. El modelo es un binario fijo: se reemplaza, nunca se modifica, y tiene que ser el mismo que usa la api para convertir las preguntas, o las búsquedas no encuentran nada con sentido. |
| **Almacén de la base de datos vectorial** | Guarda la última base publicada. Es el buzón entre los dos sistemas: la ingesta escribe ahí y el servicio la baja al disco del EC2. |

## 3. Relación entre los componentes

1. El **procesador de ingesta** (contenedor en el runner de GitHub Actions) baja el modelo de embedding (S3 `models/`) y el `faqs.txt` de la **fuente de conocimiento** (S3 `knowledge_base/`).
2. Con eso arma la base de datos vectorial dentro del contenedor: fragmentos, embeddings y colección de Chroma.
3. La comprime y la publica en el **almacén de la base de datos vectorial** (S3 `vector_db/`), reemplazando la anterior.
4. Ahí termina la ingesta. Llevar la base al EC2 es trabajo del [servicio](service.md) (`deploy-db-vector.yml`).

```mermaid
%%{init: {"themeVariables": {"fontSize": "20px", "signalColor": "#000000", "signalTextColor": "#000000", "sequenceNumberColor": "#ffffff"}, "sequence": {"messageFontSize": 20, "noteFontSize": 20, "actorFontSize": 20}}}%%
sequenceDiagram
    autonumber
    participant FC as Fuente de conocimiento<br/>(S3 knowledge_base/)
    participant PI as Procesador de ingesta<br/>(contenedor en el runner de GitHub Actions)
    participant AB as Almacén de la base de datos vectorial<br/>(S3 vector_db/)

    Note over PI: ingest.yml corre la imagen anybuddy-ingestion una vez y la descarta al terminar

    rect rgb(235,245,255)
    Note over FC,PI: Inputs (sources.py)
    PI->>PI: baja el modelo de embedding de S3 models/ (si no está ya en MODEL_CACHE_DIR)
    PI->>FC: pide el faqs.txt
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
    alt APP_ENV=production
        PI->>PI: comprime chroma_storage/ en chroma_storage.tar.gz
        PI->>AB: sube chroma_storage.tar.gz (reemplaza el anterior)
    else APP_ENV=local
        Note over PI: no sube nada, la base queda en disco
    end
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
y entrega el resultado a `sinks.py`. Los dos saben de S3; `ingest.py`, no.

**Qué es código y qué es artefacto**

| Pieza | Tipo | Dónde vive |
|---|---|---|
| Orquestación | Código | `.github/workflows/build-ingest.yml` e `ingest.yml` |
| Configuración (`APP_ENV`, buckets, keys, HNSW) | Código, leído de variables de entorno | `src/config.py` |
| Conseguir los inputs | Código | `src/sources.py` |
| Chunking, embeddings y armado de la base de datos vectorial | Código | `src/ingest.py` |
| Comprimir y publicar | Código | `src/sinks.py`, `src/utils.py` |
| Descarga de modelos | Código compartido con la api | `packages/model_loader/` |
| Imagen de ingesta | Artefacto `anybuddy-ingestion:<sha>` y `:latest` | ECR |
| Modelo de embedding | Artefacto (no lo produce este proyecto) | S3 `models/` |
| Base de datos vectorial | Artefacto `chroma_storage.tar.gz` | S3 `vector_db/` |

**Puntos clave**

- Cambiar el `faqs.txt` **no requiere construir nada**: no viaja dentro de la imagen. Basta con subirlo y correr
  `ingest.yml`.
- El tamaño de los fragmentos (500 caracteres, 50 de solape) está fijo en `ingest.py`. Los parámetros del índice HNSW
  salen de variables de entorno, pero Chroma los graba al crear la colección: cambiarlos no afecta a una ya creada.
- La api tiene que usar el mismo modelo de embedding y la misma versión de `chromadb` (`1.5.9`, como el servidor
  `chromadb/chroma:1.5.9`). Hoy eso se garantiza a mano: en `.env.prod` las dos leen la misma `EMBEDDING_MODEL_S3_KEY`, y
  los dos `requirements.txt` fijan la misma versión. No hay una ficha que viaje con la base de datos vectorial y la
  compruebe.

### 4.2. ingest.py (contenedor en el runner)

1. **Inputs** (`sources.py`): baja el modelo de embedding de S3 con `model_loader`. Si ya está en `MODEL_CACHE_DIR`, no lo
   vuelve a bajar. El `faqs.txt` depende de `APP_ENV`: en `production` se baja de S3; en `local` se lee del disco y, si
   no está, se detiene con un mensaje claro.
2. **Lectura:** carga el `faqs.txt` entero como texto.
3. **Chunking** (partir el texto): lo divide en fragmentos de hasta 500 caracteres sin cortar palabras. Prueba en orden
   párrafos, líneas, oraciones y palabras; solo si nada sirve, corta por caracteres. Cada fragmento arrastra los últimos
   ~50 caracteres del anterior (*overlap*), para que una idea partida en dos no se pierda.
4. **Embeddings** (texto → vector): pasa **todos** los fragmentos por el modelo de una vez. El pico de memoria crece con
   el tamaño del `faqs.txt`.
5. **Base de datos vectorial:** crea la colección `CHROMA_COLLECTION_NAME` (por defecto `reglamento_anyone_ai`) en `/data/chroma_storage`,
   con similitud coseno y los parámetros HNSW de `config.py`, y agrega cada fragmento con su vector y un id `chunk_<n>`.
   Usa `add()` y no `upsert()`: funciona porque la carpeta arranca vacía.
6. **Publicación** (`sinks.py`): en `production` comprime la carpeta como `chroma_storage.tar.gz`, con `chroma_storage/`
   como carpeta raíz, y la sube a `s3://<VECTOR_DB_S3_BUCKET>/<VECTOR_DB_S3_PREFIX>/`. Sin `VECTOR_DB_S3_BUCKET` se
   detiene. En `local` no sube nada: la base de datos vectorial queda en disco.
