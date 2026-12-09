# Sistema de Servicio

Responde en Discord las preguntas de los alumnos sobre la academia: links de clases, fechas de entrega y el reglamento.
Sigue estos pasos:

```
1. El bot recibe la pregunta en un canal permitido y se la pasa a la api
        ↓
2. El agente elige una herramienta con OpenAI
        ↓
3. La ejecuta: busca en el reglamento, o lee los links o las fechas
        ↓
4. OpenAI redacta la respuesta con ese resultado
        ↓
5. El bot la publica en el canal
```

Para buscar en el reglamento, la api convierte la pregunta en un embedding, pide a la base de datos vectorial los 8
fragmentos más parecidos y el reranker se queda con los 2 mejores.

**Inputs:**
- La pregunta del alumno, desde Discord.
- La base de datos vectorial que publicó la [ingesta](ingesta.md), de S3 (`vector_db/`).
- Los modelos de embedding y reranker, del GitHub Release `models-v1`.

**Output:** la respuesta en inglés, en el mismo canal de Discord.


## 1. Componentes

| Componente | Qué es |
|---|---|
| **Bot** | `discord.py`: escucha los canales permitidos y le pasa cada mensaje a la api |
| **API y agente** | FastAPI con un agente LangGraph (`gpt-4o-mini`) y 3 herramientas (*tools*). Usa dos modelos locales, el de embedding y el reranker, que carga en memoria al arrancar |
| **Base de datos vectorial** | Chroma 1.5.9, sirviendo la base que dejó la ingesta |

### 1.1. Recursos asignados a cada componente

| Componente | Recursos |
|---|---|
| **Bot** | 1. ECR `anybuddy-bot`<br>2. Contenedor con techo de 128 MB<br>3. Externo: Discord (conexión saliente) |
| **API y agente** | 1. ECR `anybuddy-api`<br>2. Contenedor con techo de 2,5 GB, publicado solo en `127.0.0.1:8080`<br>3. GitHub Release `models-v1` (modelos de embedding y reranker), guardados en el volumen de Docker `models_cache` del EBS<br>4. Externo: API de OpenAI |
| **Base de datos vectorial** | 1. Imagen oficial `chromadb/chroma:1.5.9` (Docker Hub, no ECR)<br>2. Contenedor con techo de 256 MB<br>3. Disco EBS del EC2: `/data/chroma_storage`<br>4. Origen: S3 `<project>-artifacts-<account_id>/vector_db/` |

Los tres corren en el mismo EC2 `t3.medium` (2 vCPU, 4 GB, Amazon Linux 2023 con la AMI fijada a mano, disco `gp3` de
20 GB, IP pública sin Elastic IP), dentro de una VPC propia (`10.0.0.0/16`, subred pública `10.0.1.0/24`, sin NAT) y con
un security group sin ninguna regla de entrada. La caja no tiene el código fuente: solo baja imágenes ya construidas, con
el rol `anybuddy-ec2-role` (SSM, lectura de ECR y lectura de `vector_db/` en S3).

## 2. Función de cada componente

| Componente | Función |
|---|---|
| **Bot** | Filtra los mensajes por nombre de canal, muestra "escribiendo…", le pasa la pregunta a la api y responde en Discord. No piensa: es el puente entre Discord y la api. |
| **API y agente** | Decide qué herramienta usar, la ejecuta y redacta la respuesta en inglés. Para buscar en el reglamento usa sus dos modelos, que corren en la CPU de la caja: el de embedding convierte la pregunta en vector y el reranker reordena los resultados de Chroma por relevancia real. Devuelve también si la base de datos vectorial falló (`degraded`) y en qué se fue el tiempo (`timings_ms`). |
| **Base de datos vectorial** | Devuelve los fragmentos del reglamento más parecidos a una pregunta. La consulta solo la api, por la red interna de Compose. |

## 3. Relación entre los componentes

1. Al arrancar, la **api** carga el modelo de embedding y el reranker desde el volumen `models_cache`. Si no están, o si
   `model_loader/manifest.py` pide otra versión, los baja del GitHub Release y comprueba su sha256.
2. Cuando la ingesta publica una base nueva, `deploy-db-vector.yml` la baja de S3 `vector_db/` al disco del EC2 y recrea solo la **base de datos vectorial**.
3. En cada pregunta, el **bot** recibe el mensaje de Discord y se lo pasa a la **api**. El agente elige una herramienta con OpenAI; si es la búsqueda en el reglamento, usa sus modelos y la **base de datos vectorial**. Después redacta con OpenAI y el **bot** contesta en Discord.

```mermaid
%%{init: {"themeVariables": {"fontSize": "20px", "signalColor": "#000000", "signalTextColor": "#000000", "sequenceNumberColor": "#ffffff"}, "sequence": {"messageFontSize": 20, "noteFontSize": 20, "actorFontSize": 20}}}%%
sequenceDiagram
    autonumber
    participant DC as Discord<br/>(alumnos)
    participant BOT as Bot<br/>(contenedor bot)
    participant API as API y agente<br/>(contenedor api)
    participant VDB as Base de datos vectorial<br/>(contenedor vector-db, Chroma 1.5.9)
    participant OAI as OpenAI<br/>(gpt-4o-mini)

    rect rgb(235,255,235)
    Note over API: Arranque de la api
    API->>API: carga el modelo de embedding y el reranker (del GitHub Release solo si no están en models_cache)
    end

    rect rgb(255,250,235)
    Note over VDB: Base de datos vectorial nueva
    VDB->>VDB: deploy-db-vector.yml cambia la carpeta y recrea solo vector-db
    end

    rect rgb(245,240,255)
    Note over DC,OAI: Cada pregunta
    DC->>BOT: mensaje en un canal permitido
    BOT->>API: POST /chat (message, user_id)
    API->>OAI: pregunta y herramientas disponibles
    OAI-->>API: herramienta elegida
    alt search_academy_faqs
        API->>API: convierte la pregunta en embedding
        API->>VDB: pide los 8 fragmentos más parecidos
        alt Chroma responde
            VDB-->>API: 8 fragmentos
            API->>API: el reranker se queda con los 2 mejores
        else Chroma falla
            Note over API: devuelve [Knowledge Base Error] y marca degraded
        end
    else get_class_link o get_sprint_deadline
        API->>API: lee links.json o calendar.json
    end
    API->>OAI: resultado de la herramienta
    OAI-->>API: respuesta redactada en inglés
    API-->>BOT: response, degraded y timings_ms
    BOT->>DC: responde en el canal
    end
```


## 4. Pipeline de una consulta

### 4.1. Cómo está construido el pipeline

Hay **dos niveles**:

**1. El grafo de LangGraph: la orquestación (es código)**

Está en `app/agent/graph.py` y tiene dos nodos en bucle: `agent` (el LLM con las herramientas vinculadas) y `tools`
(las ejecuta). Si el LLM pide una herramienta, va a `tools` y vuelve a `agent`; si no, termina. Una pregunta normal hace
**dos llamadas al LLM**: una para elegir la herramienta y otra para redactar.

**2. Modelos y base de datos vectorial: el conocimiento (son artefactos)**

El agente no sabe nada del reglamento por sí mismo. Lo saca de la base de datos vectorial de Chroma, que produjo la ingesta, con dos modelos
que se bajan de un GitHub Release.

**Qué es código y qué es artefacto**

| Pieza | Tipo | Dónde vive |
|---|---|---|
| Bot | Código | `apps/bot/discord_bot.py` |
| Endpoints `/chat` y `/health` | Código | `apps/api/app/main.py` |
| Grafo y estado | Código | `apps/api/app/agent/graph.py`, `state.py` |
| Herramientas | Código | `apps/api/app/agent/tools.py` |
| Cronómetro por petición | Código | `apps/api/app/timing.py` |
| Links de clases y fechas de entrega | Datos dentro de la imagen | `apps/api/app/data/links.json`, `calendar.json` |
| Modelos de embedding y reranker | Artefactos | GitHub Release `models-v1` → volumen `models_cache` |
| Base de datos vectorial del reglamento | Artefacto | S3 `vector_db/` → `/data/chroma_storage` |
| Compose de producción | Código (plantilla de Ansible) | `infra/ansible/templates/docker-compose.prod.yml` |

**Puntos clave**

- Los links y las fechas van **dentro de la imagen** de la api. Cambiarlos requiere un build y un deploy, no una ingesta.
- **No hay memoria de conversación.** El grafo se compila sin *checkpointer*: el `user_id` llega como `thread_id`, pero
  cada pregunta empieza de cero.
- Los modelos se cargan al importar el módulo. Si no están en el cache y GitHub no responde al arrancar, la api no
  levanta.
- El cliente de Chroma se crea con la primera pregunta y se reutiliza. Si Chroma está caído, la api arranca igual y
  responde con `degraded: true`.

### 4.2. bot (discord_bot.py)

1. **Filtro:** ignora sus propios mensajes y los de canales que no están en `ALLOWED_CHANNELS`. La lista es de
   **nombres**: renombrar el canal en Discord deja al bot mudo sin dar error.
2. **Envío:** muestra "escribiendo…" y manda `{message, user_id}` a `FASTAPI_URL` (por defecto `http://api:8000/chat`), con
   60 s de espera máxima.
3. **Respuesta:** con un 200 toma el campo `response`. Con otro código, o si la api no contesta, responde un mensaje de
   error fijo. **Ignora `degraded`**: si la base de datos vectorial falló, el alumno recibe la respuesta sin aviso.

El intent `message_content` tiene que estar activado también en el Developer Portal de Discord. Si no, el bot aparece
conectado pero recibe los mensajes vacíos.

### 4.3. api (/chat)

1. **Entrada:** recibe `{message, user_id}` y arranca un cronómetro solo para esa petición.
2. **Agente:** `gpt-4o-mini` (temperatura 0), con un *system prompt* que lo presenta como asistente de la academia y le
   pide responder en inglés. Elige una herramienta:
   - `get_class_link`: lee `links.json` (clases teóricas, prácticas, Notion);
   - `get_sprint_deadline`: lee `calendar.json` (sprints 1 a 4);
   - `search_academy_faqs`: la búsqueda en el reglamento (paso 3).
3. **Búsqueda en el reglamento:** convierte la pregunta en vector, pide a Chroma los **8** fragmentos más parecidos, el
   reranker los puntúa por parejas (pregunta, fragmento) y se queda con los `RERANKER_BEST_N_CHUNKS` mejores (2 por
   defecto). Si Chroma falla, no lanza error: devuelve un texto que empieza con `[Knowledge Base Error]`.
4. **Redacción:** el agente recibe el resultado y escribe la respuesta.
5. **Salida:** un JSON con `response`, `degraded` (si alguna herramienta devolvió la marca de error) y `timings_ms` (total,
   LLM, herramientas, el resto y cuántas llamadas al LLM hubo). Cualquier excepción devuelve un 500.

`GET /health` contesta `{"status": "ok"}` sin tocar el LLM ni Chroma: confirma que el proceso está vivo, nada más.


## 5. Setup

El setup (`setup/`, lo lanza el `Makefile`) levanta el servicio desde una cuenta de AWS vacía. Lee un solo archivo,
`.env` (plantilla: `.env.example`), con la cuenta, el repo de GitHub y los tres secretos. Antes hay que tener la
[ingesta](ingesta.md) creada y corrida (`make ingest-create` y `make ingest-run`): el servicio necesita la base que
ella publica.

**Lógica:** corre los pasos en orden. Cada paso primero revisa y solo cambia lo que falta, así que se puede repetir
sin riesgo: si se corta, al volver a correrlo sigue desde donde quedó. Antes de tocar AWS muestra lo que va a hacer y
pide confirmación.

**Qué hace `make serve-create`:**

1. Revisa las herramientas (git, Terraform, AWS CLI, GitHub CLI, jq, curl) e instala con Homebrew las que falten.
2. Abre las sesiones de AWS (SSO, en el navegador) y de GitHub.
3. Crea la base compartida con la ingesta: el bucket del estado de Terraform y el acceso de GitHub a AWS (OIDC).
4. Crea la infra del servicio con Terraform: la red, el EC2, los repos de ECR, el bucket de Ansible y los roles.
5. Sube a GitHub las variables y el secreto `ENV_PROD`.
6. Construye las imágenes de la api y el bot (`build-app.yml`).
7. Las despliega en el EC2 (`deploy-app.yml`) y espera a que la api responda y el bot se conecte.
8. Deja la base vectorial en el EC2 (`deploy-db-vector.yml`).

Desde el paso 4 cobra: el EC2 t3.medium cuesta unos USD 30–35 al mes mientras esté prendido.

**Comandos:**

| Comando | Qué hace |
|---|---|
| `make serve-create` | Crea lo que falte (los 8 pasos) |
| `make serve-check` | Solo lee: qué está listo y qué falta |
| `make serve-test` | Desde adentro del EC2: `/health` y tres preguntas a `/chat`, una por herramienta |
| `make serve-status` | Los contenedores y la memoria del EC2 |
| `make serve-destroy` | Borra la infra del servicio (el EC2 deja de cobrar); nunca la base compartida ni la ingesta |
