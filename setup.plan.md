# Plan: setup automático de los dos sistemas

Objetivo: que alguien que clona el repo levante la **ingesta** y el **servicio** desde una cuenta de AWS vacía con un
comando por sistema, y pueda comprobar, probar y apagar cada uno con otro comando.

El contrato:

> **Una persona crea las cuentas y llena dos archivos. `make` hace todo lo demás, y lo comprueba.**

Este plan sigue el patrón que ya funciona en smartestate y vantix, adaptado a anybuddy.


## 1. Qué hace la persona y qué hace `make`

**A mano, una sola vez** (no se puede automatizar: son cuentas, permisos o interruptores en un portal):

| Qué | Para qué |
|---|---|
| Cuenta de AWS con IAM Identity Center (SSO): tu usuario asignado al permission set `AnybuddyIaC` (ver §2.1) | Terraform y la CLI de AWS, con credenciales temporales |
| Repo en GitHub (este o un fork) con permisos de admin | Variables, secretos y workflows |
| `gh auth login` | La CLI de GitHub |
| Bot de Discord creado, con el intent `message_content` activado en el Developer Portal | Sin el intent el bot recibe los mensajes vacíos, y nada lo puede comprobar desde afuera |
| Clave de API de OpenAI | El agente |
| `cp .env.example .env` y `cp .env.prod.example .env.prod`, y completarlos | Los datos del setup |

**Todo lo demás lo hace `setup/`**: estado de Terraform, infra, variables y secretos de GitHub, builds, deploys, la
primera ingesta y las pruebas de punta a punta.


## 2. Dos archivos de entrada, separados a propósito

| Archivo | Qué lleva | Quién lo lee | ¿Secretos? |
|---|---|---|---|
| `.env` | Configuración del setup: `AWS_SSO_START_URL`, `AWS_SSO_REGION`, `AWS_ACCOUNT_ID`, `AWS_ROLE_NAME`, `AWS_PROFILE`, `AWS_REGION`, `GITHUB_REPO` | Solo `setup/`, en tu máquina | No |
| `.env.prod` | Lo que necesitan los contenedores: `OPENAI_API_KEY`, `DISCORD_BOT_TOKEN`, `ALLOWED_CHANNELS` | `setup/` lo sube como secret `ENV_PROD` | Sí |

Las **credenciales de AWS no van en ninguno de los dos**: no hay claves fijas en ningún lado. El ingeniero entra por
SSO en el navegador y recibe credenciales temporales; el paso 02 crea el perfil de la CLI con los datos de `.env` y
hace el login. Desaparecen el usuario IAM `anybuddy-terraform` y el archivo `.env.aws`.

Los valores que no son secretos **no los escribe nadie**: `setup/` los arma y los agrega al secret antes de subirlo
(`VECTOR_DB_S3_BUCKET`, `VECTOR_DB_S3_PREFIX=vector_db`, `S3_INDEX_URI`, `AWS_REGION`, `APP_ENV=production`,
`CHROMA_HOST`, `CHROMA_PORT`, `CHROMA_COLLECTION_NAME`, `FASTAPI_URL`, `MODELS_CACHE_DIR`). El bucket sale de la
convención de nombres (`anybuddy-artifacts-<cuenta>`), no de un output, así `ENV_PROD` se arma igual sin importar qué
sistema se creó primero. `.env.prod` se reduce a los tres secretos reales.

El `.env` de desarrollo de antes se renombró a `.env.old` (gitignored) y no lo lee nadie.

### 2.1. Credenciales de AWS: SSO y permisos versionados

**Una vez por cuenta de AWS** (un admin, en la consola):

1. Activar IAM Identity Center y crear el usuario. Si ya está activado, se reutiliza.
2. Crear en IAM la política `iac-anybuddy`. El paso 02 la deja en `setup/logs/aws-policies/` con la cuenta y la región
   ya puestas, lista para pegar; el JSON del repo (`infra/terraform/bootstrap/policies/iac-anybuddy.json`) conserva los
   marcadores `ACCOUNT_ID` y `REGION`.
3. Crear el permission set `AnybuddyIaC` con esa política (*Customer managed policies*) y asignárselo al usuario en la
   cuenta.

**Cada ingeniero:** `AWS_SSO_START_URL` y `AWS_ROLE_NAME=AnybuddyIaC` en `.env`. El paso 02 hace el resto.

La política vive **versionada en el repo** y limita a Terraform a los recursos `anybuddy-*` (mínimo privilegio). Si
cambia, se actualiza en IAM (*Edit → JSON*), y el paso 02 compara la del repo con la de la cuenta y avisa si difieren.

`.env` se valida línea por línea antes de tocar nada (como `setup/common/env.sh` de smartestate): solo claves
conocidas, cada una con su formato, y un mensaje claro de qué falta.


## 3. Estructura

```
Makefile                      fachada: make <sistema>-<acción>
.env.example                  plantilla del setup (sin secretos)
.env.prod.example             plantilla de los secretos de los contenedores
setup/
  run.sh                      orquestador: create | check | test | destroy
  common/
    ui.sh                     ok / err / todo / spin / confirmar
    env.sh                    lee y valida .env y .env.prod
    step.sh                   el contrato de un paso (review → apply → verify)
    aws.sh                    sesión, cuenta, región
    github.sh                 sesión, permisos, variables, secretos, workflows
    terraform.sh              init con backend.hcl, plan, apply, outputs
    ssm.sh                    correr un comando en el EC2 por SSM y leer su salida
  shared/                     pasos que usan los dos sistemas
    01_tools.sh
    02_sessions.sh
    03_base.sh
    04_infra.sh
    05_github.sh
  ingest/
    system.sh                 nombre, variables requeridas, lista de pasos, costo
    06_image.sh
    07_run.sh
    test.sh
    destroy.sh
  serve/
    system.sh
    06_images.sh
    07_deploy.sh
    08_vector_db.sh
    test.sh
    destroy.sh
  logs/                       un registro por ejecución (gitignored)
```

**Modular**: cada paso es un archivo con una sola responsabilidad, y lo que es de los dos sistemas vive una sola vez en
`shared/`. **Reutilizable**: `common/` no sabe nada de anybuddy; se puede copiar a otro proyecto, como pasó entre
vantix y smartestate.


## 4. El contrato de un paso

Cada paso define tres funciones y termina con `run_step`, igual que en smartestate:

| Función | Qué hace |
|---|---|
| `review` | Solo lee. Marca con `todo "…"` cada cosa que falta |
| `apply` | Hace solo lo que falta |
| `verify` | Comprueba el resultado (por defecto, repite `review`) |

Consecuencias:

- **Idempotente**: repetir cualquier comando es seguro. Lo que ya está listo no se repite.
- **`check` es gratis y seguro**: corre solo los `review` de todos los pasos y no toca nada.
- **Si un paso falla**, el orquestador dice en cuál se detuvo, deja el registro en `setup/logs/` y repetir el comando
  sigue desde ahí.
- **Terraform muestra el plan antes de aplicar**, y un plan que reemplace o destruya algo pide confirmación.


## 5. Comandos

| Sistema | Crear | Revisar | Probar | Apagar |
|---|---|---|---|---|
| Ingesta | `make ingest-create` | `make ingest-check` | `make ingest-test` | `make ingest-destroy` |
| Servicio | `make serve-create` | `make serve-check` | `make serve-test` | `make serve-destroy` |

Más tres de uso diario:

| Comando | Qué hace |
|---|---|
| `make ingest-run` | Lanza `ingest.yml` y espera a que termine (por ejemplo, para reintentar) |
| `make ingest-local` | Corre la ingesta en tu máquina, sin AWS (`run_local.sh`) |
| `make serve-status` | `docker ps` y memoria del EC2, por SSM |

**Orden desde cero:** `make serve-create` → `make ingest-create`. Los dos aseguran la infra compartida, así que
cualquiera de los dos puede ir primero, pero así el bot queda respondiendo en cuanto termina la ingesta.

**Apagar:** en cualquier orden. Cada `destroy` borra el stack entero de su sistema (§6) y nada más; la base (bucket
del estado y proveedor OIDC) no se borra nunca desde `make`.


## 6. La infra, en dos sistemas

Terraform se parte en tres stacks, cada uno con su propio estado en el bucket del tfstate. Así cada sistema se crea y
se apaga entero sin tocar el otro, con un `terraform destroy` normal y sin variables que prendan o apaguen piezas.

| Stack | Estado | Qué crea | Se borra con |
|---|---|---|---|
| `bootstrap/` (base) | `bootstrap/terraform.tfstate` | Bucket del tfstate y proveedor OIDC de GitHub (o lo reutiliza si la cuenta ya tiene uno) | Nunca desde `make` |
| `ingest/` | `tfstate/ingest.tfstate` | Bucket `anybuddy-artifacts-<cuenta>` (`vector_db/`), ECR `anybuddy-ingestion`, rol `anybuddy-gha-ingest` | `make ingest-destroy` |
| `serve/` | `tfstate/serve.tfstate` | Red, EC2 con su rol, ECR `anybuddy-api` y `anybuddy-bot`, bucket `anybuddy-ansible-<cuenta>` (buzón de Ansible), rol `anybuddy-gha-serve` | `make serve-destroy` |

Por qué así:

- **El OIDC va a la base** porque los dos sistemas lo usan y AWS admite uno solo por cuenta.
- **Un rol de GitHub por sistema**: el de ingesta no puede tocar el EC2 y el del servicio no puede escribir la base
  vectorial. En GitHub quedan dos variables, `AWS_ROLE_ARN_INGEST` y `AWS_ROLE_ARN_SERVE`.
- **El servicio no depende del estado de la ingesta**: lee `vector_db/` del bucket por su nombre, que es fijo. Por
  eso cualquiera de los dos se puede crear primero; si la base todavía no existe, el paso 08 lo avisa.
- **El buzón de Ansible es del servicio**: antes vivía en el bucket de artefactos, y apagar la ingesta habría roto los
  deploys.
- **Apagar la ingesta borra su bucket** (`force_destroy`): `vector_db/` se regenera corriendo la ingesta.

Los módulos actuales se reparten entre los dos stacks; no se reescriben, salvo `iam`, que se parte en uno por sistema.

## 7. Pasos

### 7.1. Compartidos (`setup/shared/`)

| # | Paso | review | apply |
|---|---|---|---|
| 01 | Herramientas | `git`, `terraform` ≥ 1.10, `aws`, `gh`, `jq`, `curl` (`docker` lo revisa `ingest-test`, que es el único que lo usa) | Instala con Homebrew lo que falte |
| 02 | Sesiones | Perfil SSO con la cuenta y el rol de `.env`; la política de la cuenta igual a la del repo; `gh auth status` con permisos de admin sobre `GITHUB_REPO` | Crea el perfil y hace `aws sso login`; si falta el rol, genera la política lista para pegar; `gh auth login` |
| 03 | Base | El bucket `<project>-tfstate-<cuenta>` y el proveedor OIDC existen; los `backend.hcl` de los dos stacks apuntan al bucket | `bootstrap/`: `apply` + `init -migrate-state -force-copy` |
| 04 | Infra del sistema | `terraform plan` del stack del sistema sin cambios | Muestra el plan, pide confirmar y aplica |
| 05 | GitHub | `AWS_ROLE_ARN_<SISTEMA>` y `TFSTATE_BUCKET` tienen el valor esperado (salen de la convención de nombres); `ENV_PROD` existe y su hash coincide con el de la última subida | Las carga con `gh variable set` y `gh secret set ENV_PROD` (secretos de `.env.prod` + valores armados por `setup/`) |

Los pasos 04 y 05 son el mismo archivo para los dos sistemas: reciben el stack y el nombre del rol desde `system.sh`.

El paso 03 resuelve dos casos de borde que en smartestate ya aparecieron:

- **Proveedor OIDC de GitHub**: AWS admite uno por cuenta. Si ya existe porque otro proyecto lo creó (en esta cuenta,
  smartestate), se reutiliza en vez de fallar (variable `create_github_oidc_provider` en `bootstrap/`).
- **`github_repo`** sale de `GITHUB_REPO` en `.env`, así un fork autoriza a su propio repo y no al original.

### 7.2. Ingesta (`setup/ingest/`)

| # | Paso | review | apply |
|---|---|---|---|
| 01–05 | Compartidos | | |
| 06 | Imagen | ECR tiene `anybuddy-ingestion` del último commit de main que cambió la ingesta, o de uno posterior | Si no hay un build en curso, `gh workflow run build-ingest.yml`; espera (`gh run watch --exit-status`) |
| 07 | Primera ingesta | `vector_db/chroma_storage.tar.gz` existe en el bucket y no hay una ingesta en curso | Espera la ingesta encadenada por el build; si no aparece, lanza `ingest.yml` |

**Costo:** nada fijo. El runner es gratis porque el repo es público; S3 y ECR cuestan centavos al mes.

### 7.3. Servicio (`setup/serve/`)

| # | Paso | review | apply |
|---|---|---|---|
| 01–05 | Compartidos | | |
| 06 | Imágenes | ECR tiene `anybuddy-api` y `anybuddy-bot` del último commit de main que cambió cada una, o de uno posterior | Si no hay un build en curso, `gh workflow run build-app.yml` (a mano construye las dos) y espera |
| 07 | Deploy | Por SSM: los tres contenedores `Up`, `curl 127.0.0.1:8080/health` da 200 y el log del bot dice que se conectó a Discord | Espera el `deploy-app.yml` encadenado al build o lo lanza; después reintenta la revisión hasta 10 min (la api baja los modelos al arrancar) |
| 08 | Base de datos vectorial | Hay `chroma.sqlite3` en `/data/chroma_storage` del EC2 | Si ya está en S3, `gh workflow run deploy-db-vector.yml`; si no, avisa: `make ingest-create` |

**Costo:** desde el paso 04, el EC2 `t3.medium` (~USD 30–35 al mes). `make serve-destroy` lo apaga.


## 8. Probado de punta a punta

Un setup que termina en verde no prueba que el sistema funcione. Por eso cada sistema tiene un `test`, que usa el
sistema real como lo usaría un alumno, y una prueba del setup mismo.

### 8.1. `make ingest-test`

1. Corre la ingesta en local contra el `faqs.txt` del repo (`run_local.sh`, sin AWS).
2. Abre la base resultante (`setup/ingest/check_db.py`, dentro de la misma imagen) y comprueba que la colección existe,
   que tiene tantos fragmentos como produce el chunking y que tres preguntas conocidas, escritas como las haría un
   alumno, traen su fragmento entre los 3 primeros. Usa el mismo modelo y la misma consulta que la api.
3. Si la ingesta remota está creada, comprueba también que el objeto de S3 es más nuevo que el último commit del
   `faqs.txt`.

### 8.2. `make serve-test`

Todo por SSM, desde adentro del EC2 (la api solo escucha en `127.0.0.1`):

1. `GET /health` → 200.
2. `POST /chat` con tres preguntas fijas, una por herramienta (link de clase, fecha de entrega, reglamento). Cada una
   tiene que volver con `response` no vacío y `degraded: false`. La de reglamento comprueba de paso que Chroma tiene
   la base y que los modelos cargaron.
3. Imprime `timings_ms` para tener una referencia de latencia.

No prueba Discord: eso exigiría un segundo bot. El paso 07 sí comprueba que el contenedor del bot está `Up` y que su
log no tiene errores de login.

### 8.3. La prueba del setup

El setup se considera probado cuando este ciclo corre limpio en una cuenta de AWS sin nada del proyecto:

```
make serve-create → make ingest-create → make serve-test → make ingest-test
→ make serve-check (todo ✔) → make serve-destroy → make ingest-destroy → make serve-check (✘ lo esperado)
```

Y dos variantes que rompen setups en la práctica:

- **Repetir `create` sobre algo ya creado**: no debe cambiar nada (prueba de idempotencia).
- **Cortarlo a mitad** (Ctrl+C durante el paso 04 o 07) **y repetir**: tiene que seguir, no empezar de cero.

En CI, sin AWS: `shellcheck` sobre `setup/`, `terraform fmt -check` y `validate` en los dos stacks, y `make
ingest-test` solo la parte local.


## 9. Eficiencia

- **No rehacer lo que ya existe**: el paso de imágenes mira si ECR ya tiene la del `sha` actual antes de lanzar un
  build de 15 minutos.
- **Esperar en vez de adivinar**: `gh run watch --exit-status` y un sondeo de SSM, en lugar de `sleep` fijos.
- **Cada sistema aplica solo su stack**: crear la ingesta no planifica la red ni el EC2.
- **Los modelos no pasan por la máquina del ingeniero**: los baja cada contenedor del Release, con cache.


## 10. Cambios que necesita el código actual

1. ✅ Terraform en tres stacks (§6): `bootstrap/` suma el proveedor OIDC; nuevos `ingest/` y `serve/`, cada uno con su
   `backend.hcl` (los escribe `bootstrap/`); `modules/iam` se parte en un rol por sistema.
2. ✅ `github_repo` sale de `.env` (`TF_VAR_github_repo`), no fijo en `terraform.tfvars`.
3. ✅ `bootstrap/`: variable `create_github_oidc_provider` para reutilizar un proveedor OIDC existente, y `-force-copy` en
   la migración, para correr sin preguntar.
4. ✅ Workflows: `AWS_ROLE_ARN_INGEST` en `build-ingest` e `ingest`; `AWS_ROLE_ARN_SERVE` y la key
   `tfstate/serve.tfstate` en `build-app`, `deploy-app` y `deploy-db-vector`. Ansible usa el bucket
   `anybuddy-ansible-<cuenta>`.
5. ✅ Política `iac-anybuddy`: suma el bucket `anybuddy-ansible-<cuenta>`.
6. ✅ `.env.prod.example`: se reduce a los tres secretos; el resto lo arma `setup/`.
7. ✅ `.gitignore`: `setup/logs/` y `.env.old`.
8. ✅ `infra/terraform/bootstrap/policies/iac-anybuddy.json`: la política de Terraform, versionada, con `ACCOUNT_ID` y
   `REGION` como marcadores. Escrita desde el código de Terraform y acotada a `anybuddy-*`; su `README.md` explica cómo
   instalarla.
9. ✅ Fuera `.env.aws` y el usuario IAM `anybuddy-terraform` (2026-12-09, con SSO ya probado).
10. `docs/setup.md` nuevo, con los comandos y los requisitos (el equivalente al de smartestate).


## 11. Fases

| Fase | Qué | Listo cuando |
|---|---|---|
| 1 | Terraform en tres stacks (§6); `common/`, `run.sh`, `Makefile`, `.env.example` y los pasos compartidos 01–05 | `make serve-check` lista lo que falta en una cuenta vacía |
| 2 | Pasos de la ingesta y `ingest-test` | `make ingest-create` y `make ingest-test` en verde |
| 3 | Pasos del servicio y `serve-test` | `make serve-create` y `make serve-test` en verde |
| 4 | `destroy` de los dos | El ciclo completo de §8.3 corre limpio |
| 5 | `docs/setup.md` y CI | Otra persona lo corre solo con la doc |


## 12. Decisiones tomadas

- **Autenticación de AWS: SSO** (IAM Identity Center), como en smartestate. Sin claves fijas en disco ni en el repo.
- **Permisos de Terraform: versionados** en `bootstrap/policies/`, para que una cuenta nueva no dependa de copiar una
  política que solo existe en la consola.
- **`.env` es del setup**; el `.env` de desarrollo anterior pasó a `.env.old`.
- **La infra se parte en dos sistemas** (§6), con la base compartida aparte: cada `destroy` es un `terraform destroy`
  de su stack.
- **Las variables que no son secretas las arma `setup/`**, incluidas `VECTOR_DB_S3_PREFIX` y `CHROMA_COLLECTION_NAME`.
- **El setup trabaja sobre `main`**: la fase 1 se hace en `reproducibilidad`, que se mergea antes de la fase 2, porque
  los workflows solo se encadenan en `main`.
- **La prueba desde cero se corre en la cuenta actual** (`176285591978`): el 2026-12-09 se borró toda la infra vieja y
  quedó vacía, salvo el proveedor OIDC que comparte con smartestate.
