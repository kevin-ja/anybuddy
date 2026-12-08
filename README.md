# anybuddy 2.0

## Casuísticas de CI/CD — resumen

| Casuística | Parte afectada | Workflow | Qué hace | Resultado |
|---|---|---|---|---|
| **1 · Cambia código de api o bot** | Servicio: api y bot | `build-app.yml` → `deploy-app.yml` | Construye la imagen de api y/o bot y la despliega en el EC2 | api y bot nuevos. La ingesta no corre y la base de datos vectorial no se toca |
| **2 · Cambia código de la ingesta** | Ingesta: procesador de ingesta | `build-ingest.yml` → `ingest.yml` → `deploy-db-vector.yml` | Construye la imagen, la corre en el runner y baja la base al EC2 | Base de datos vectorial nueva en S3 y sirviendo en el EC2. api y bot no se enteran |
| **3 · Cambia el `faqs.txt`** | Ingesta: fuente de conocimiento | `ingest.yml` (a mano) → `deploy-db-vector.yml` | Corre la imagen `:latest` que ya estaba con el `faqs.txt` nuevo, sin build, y baja la base al EC2 | Base de datos vectorial nueva en S3 y sirviendo en el EC2 |
| **4 · Cambian app e ingesta en el mismo push** | Los dos sistemas | `build-app.yml` y `build-ingest.yml` en paralelo, luego cada uno su cadena | Despliega la app primero; la ingesta corre en paralelo y la base llega al final | api, bot y base de datos vectorial nuevos. Si la ingesta falla, la app ya quedó desplegada |

Cada caso está explicado paso a paso más abajo, en "Flujo CI/CD — casuísticas".

## Flujo CI/CD — vista general

Todo el pipeline se entiende con una distinción, y conviene tenerla clara antes de mirar
el diagrama: **api y bot son estado; la ingesta es un evento.**

- **api y bot** son servicios permanentes. Desplegarlos significa dejarlos *corriendo con
  la imagen nueva*. Eso es un **estado deseado**, y `docker compose up -d` sabe llegar solo:
  compara la imagen del contenedor con la que acaba de bajar, ve que cambió y lo recrea.
- **La ingesta** arranca, trabaja un par de minutos y muere. No hay ningún contenedor suyo corriendo
  que haya que corregir, así que `up -d` no tiene nada que comparar ni nada que hacer. Su
  producto no es un contenedor: es el `vector_db` que queda en S3.

De ahí sale la regla que gobierna el pipeline: **una imagen nueva es una receta nueva, no
un plato cocinado.** Para api y bot esas dos cosas son lo mismo, porque la imagen *es* lo
que se sirve. 

Para la ingesta hay un paso en el medio que ningún `up -d` puede deducir:
**hay que ejecutarla.** Por eso su plano tiene un workflow que el otro no tiene.

```
                              ¿QUÉ CAMBIÓ?
                                    │
        ┌───────────────────────────┴────────────────────────────┐
        ▼                                                        ▼
   ┌──────────┐                                          ┌──────────────┐
   │  LA APP  │                                          │  LA INGESTA  │
   └──────────┘                                          └──────────────┘
  apps/api · apps/bot                          pipelines/ingestion    faqs.txt
        │                                                │               │
        ▼                                                ▼               ▼
   build-app.yml                                 build-ingest.yml    subir a S3
   construye api y/o bot                         construye la imagen  + Run workflow
        │                                                │                 │
        ▼                                                ▼                 │
   ECR (api, bot)                              ECR (ingestion)              │
        │                                                │                 │
        ▼                                                └────────┬────────┘
   deploy-app.yml                                                 ▼
   pull + up -d                                             ingest.yml
   + bootstrap de la caja                    runner de GHA · docker run --rm
        │                                          chunking, embeddings
        ▼                                                        │
   api · bot en la                                               ▼
   versión nueva                                        vector_db → S3
                                                                 │
                                                                 ▼
                                                       deploy-db-vector.yml
                                                       fetch + up -d
                                                       --force-recreate vector-db
                                                                 │
                                                                 ▼
                                                        vector-db con el
                                                        índice nuevo

   Los dos workflows que entran al EC2 (deploy-app y deploy-db-vector)
   comparten el grupo de concurrencia "ec2": hacen fila, nunca se pisan.
   Siempre por SSM, sin SSH y sin puertos de entrada.

   ingest.yml NO entra: corre el contenedor en el propio runner de GitHub.
   Se mudó ahí cuando la caja era un t3.small de 2 GB y no cabía junto a
   api, bot y Chroma.
```


> **Por qué `--force-recreate` solo para `vector-db`.** Es el caso inverso al de api y bot, y
> por eso necesita una excepción. La imagen de Chroma (`chromadb/chroma:1.5.9`) **no cambió**:
> lo que cambió son los datos montados debajo, y eso Docker no lo mira — `up -d` lo dejaría
> intacto sirviendo el índice viejo. Encima `fetch_vector_db.sh` no rellena la carpeta del
> índice: la **intercambia** por otra con el mismo nombre, y el bind mount se resuelve una
> sola vez al arrancar, así que el contenedor sigue enganchado a la carpeta original.
> Sin recrearlo, el índice nuevo no llega nunca — y falla en silencio.

## Flujo CI/CD — casuísticas

Las cuatro situaciones que pueden pasar, paso a paso.

### 1 · Cambia código de api o bot

```
push a main 
si hubo cambios en apps/api/ o apps/bot/ (Github)
   │
   ▼ 
build-app.yml (Github Actions)
   ├─ job changes  → compara con el commit anterior
   │                 → matriz: [api], [bot] o las dos
   └─ job build    → OIDC → login en ECR
                   → docker build (contexto = raíz del repo)
                   → push con 2 tags: el SHA y latest
   │
   ▼
deploy-app.yml (Ansible)
   ├─ job guard    → ¿build-app construyó algo, o solo terminó bien?
   │                 si la matriz salió vacía, corta acá y no despliega
   ├─ toma el grupo de concurrencia "ec2" (si hay algo corriendo, espera)
   ├─ acción ec2-access: OIDC · instala SSM plugin + Ansible
   │                     lee instance_id y ecr_registry del tfstate
   │                     espera a que SSM diga Online
   └─ ansible-playbook playbook.yml --tags bootstrap,app
        · instala Docker y el plugin compose si faltan
        · copia el compose y fetch_vector_db.sh, escribe .env.prod (0600)
        · login en ECR con el instance profile
        · el índice: SOLO lo baja si la carpeta no existía
        · mide el disco: si quedan menos de 8 GB libres, prune; si aun así
          no entra la imagen nueva, para con un mensaje claro
        · docker compose pull   → trae el :latest nuevo
        · docker compose up -d  → el ID de imagen cambió → recrea api y/o bot
        · docker image prune -f → borra la imagen vieja, que quedó sin uso
        · docker compose ps + df -h
```

**Lo que NO pasa:** `build-ingest` no arranca, la ingesta no corre, el índice no se toca.
`vector-db` sigue corriendo intacto porque su imagen (`chromadb/chroma:1.5.9`) no cambió.

---

### 2 · Cambia código de la ingesta

```
[push a main] (GitHub) 
Si hubo cambios en pipelines/ingestion/
   │
   ▼ 
[build-ingest.yml] (GitHub actions)
   └─ se crea la imagen de ingest
   │
   ▼ 
[ingest.yml] (GitHub actions)
   ├─ Crea la BD vectorial/índice EN EL RUNNER y la sube al bucket de S3
   └─ el EC2 no se toca en todo el paso
        · escribe el .env.prod del secret ENV_PROD (el runner nace limpio)
        · docker pull anybuddy-ingestion:latest   ← el mismo ECR de siempre
        · docker run --rm --env-file .env.prod   ← SIN montar /data/chroma_storage
             + las credenciales de AWS por -e: dentro de un contenedor en el
               runner no hay rol de instancia que boto3 pueda descubrir solo
             baja faqs.txt y el modelo de embeddings de S3
             chunking + embeddings → arma Chroma DENTRO del contenedor
             APP_ENV=production → comprime y sube a s3://…/vector_db/
        · el disco del runner se tira a la basura al terminar el job
   │
   ▼
[deploy-db-vector.yml] (Ansible)
   ├─ toma el grupo de concurrencia "ec2" (si hay algo corriendo, espera)
   └─ ansible-playbook playbook.yml --tags vector-db -e refresh_index=true
        · fetch_vector_db.sh: baja el .tar.gz, extrae en .new,
          renombra la actual a .old y .new pasa a ser chroma_storage
        · docker compose up -d --force-recreate vector-db
   │
   ▼
Chroma renace apuntando a la carpeta nueva. api y bot NI SE ENTERAN.
```

Dos detalles que explican el diseño: la ingesta **no monta** la carpeta del índice a
propósito (sería escribir por debajo de Chroma mientras está sirviendo), y el
`--force-recreate` es obligatorio porque el script *intercambia* la carpeta y el bind mount
del contenedor quedó enganchado a la vieja.

**`deploy-app.yml` no corre**: escucha a `build-app`, que no arrancó.

> **Por qué `deploy-app` mira si se construyó algo.** `build-app` también arranca por
> cambios que no producen imagen —sus `paths` incluyen la acción `ec2-access` y el propio
> `build-app.yml`—, y en ese caso la matriz sale vacía, el job `build` queda en `skipped` y
> el workflow **igual termina en `success`**. Como `workflow_run` solo avisa que el otro
> terminó, sin el `guard` un comentario en un `.yml` disparaba un deploy entero. Pasó el
> 19/08.

---

### 3 · Cambia el `faqs.txt` del knowledge base

**No pasa nada de forma automática.** No hay push, no hay build, y subir un archivo a S3 no
dispara nada por sí solo.

```bash
aws s3 cp faqs.txt s3://anybuddy-artifacts/knowledge_base/faqs.txt --region us-east-2
gh workflow run ingest.yml
```

Desde ahí es **el mismo camino que la casuística 2, pero sin build**: la ingesta usa la
imagen `:latest` que ya estaba en ECR. Y al terminar, `deploy-db-vector.yml` se encadena
solo — el `workflow_run` no distingue si `ingest` arrancó a mano o automático.

Un comando, y el resto va solo.

---

### 4 · Cambian los dos a la vez, en el mismo push

Los `paths` de los dos builds matchean, así que **arrancan en paralelo**. Tienen grupos de
concurrencia distintos, no se estorban.

```
push
 ├──► build-app.yml      ~7 min (api)  ó ~1 min (bot)
 └──► build-ingest.yml   ~15 min
        │
build-app termina primero
 └──► deploy-app.yml ────► toma "ec2" ─── despliega api/bot
                           (la caja, sola para él)

build-ingest termina
 └──► ingest.yml ──► corre en el runner, EN PARALELO, ~2 min
                          │           (no pide "ec2": no entra a la caja)
                          ▼
                  deploy-db-vector.yml ──► toma "ec2" ──► índice nuevo
```

Sale en el orden correcto —**app primero, ingesta después, índice al final**— sin haberlo
forzado. Y desde que la ingesta corre en el runner, ni siquiera hace falta esperarla: el
vectorizado se solapa con el deploy de la app en vez de ir detrás. El único que hace fila
es `deploy-db-vector`, y para cuando llega la caja ya está libre.

Y lo importante: si `build-ingest` o la ingesta fallan, **el deploy de api y bot ya
ocurrió**. Ese acoplamiento es justamente lo que la separación en dos planos elimina.

Lo mismo aplica si tocás `packages/model_loader/`, que está en los `paths` de los dos.