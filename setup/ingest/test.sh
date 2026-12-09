# Paso: Prueba de la ingesta
#
# 1. Corre la ingesta en local contra el faqs.txt del repo (run_local.sh, sin AWS).
# 2. Abre la base resultante: cuenta los fragmentos y hace tres preguntas conocidas (check_db.py).
# 3. Con .env: la base de S3 tiene que ser más nueva que el último cambio del faqs.txt en main.
. "$(dirname "${BASH_SOURCE[0]}")/../common/step.sh"

IMAGE="anybuddy-ingestion"
FAQS="pipelines/ingestion/knowledge_base/faqs.txt"
KEY="vector_db/chroma_storage.tar.gz"
MODELS_CACHE="$ROOT/pipelines/ingestion/models"

local_ingest() {
  ( umask 077 && printf 'APP_ENV=local\n' > "$WORK/env" ) || return 1
  ENV_FILE="$WORK/env" HOST_DB_PATH="$WORK/db" HOST_MODELS_PATH="$MODELS_CACHE" bash "$ROOT/pipelines/ingestion/run_local.sh"
}

check_db() {
  docker run --rm --entrypoint python \
    -e APP_ENV=local \
    -v "$WORK/db:/data/chroma_storage" \
    -v "$MODELS_CACHE:/app/pipelines/ingestion/models" \
    -v "$ROOT/setup/ingest/check_db.py:/check/check_db.py:ro" \
    "$IMAGE" /check/check_db.py
}

# A ISO 8601 en UTC, comparable como texto.
utc() { date -u -j -f '%Y-%m-%dT%H:%M:%S%z' "$(printf '%s' "$1" | sed -E 's/\.[0-9]+//; s/Z$/+0000/; s/([+-][0-9]{2}):([0-9]{2})$/\1\2/')" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null \
  || date -u -d "$1" +%Y-%m-%dT%H:%M:%SZ; }

remote() {
  local s3 commit
  check_aws
  spin "Buscando la base en s3://$ARTIFACTS_BUCKET/$KEY" aws s3api head-object --bucket "$ARTIFACTS_BUCKET" --key "$KEY" \
    --query LastModified --output text || { todo "Base de S3: no existe (make ingest-create)"; return; }
  s3="$(utc "$(tail -n 1 "$LOG")")"
  spin "Trayendo main de GitHub" git -C "$ROOT" fetch --quiet origin main || { show_log; todo "No se pudo traer main"; return; }
  commit="$(utc "$(git -C "$ROOT" log -1 --format=%cI origin/main -- "$FAQS")")"
  if [[ "$s3" > "$commit" ]]; then ok "Base de S3 ($s3) más nueva que el último cambio del faqs.txt ($commit)"
  else todo "Base de S3 ($s3) más vieja que el último cambio del faqs.txt ($commit): make ingest-run"; fi
}

body() {
  have docker || die "Falta Docker: instala Docker Desktop."
  spin "Comprobando Docker" docker info || die "Docker no está corriendo: abre Docker Desktop."
  info "Corriendo la ingesta en local (la primera vez construye la imagen y baja el modelo: tarda)."
  if spin "Ingesta local" local_ingest; then ok "Ingesta local: terminó"
  else show_log; todo "Ingesta local: falló"; return; fi
  spin "Revisando la base" check_db
  grep -E '^  [✔✘] ' "$LOG"
  grep -qE '^  ✘ ' "$LOG" && TODO+=("check_db")
  grep -qE '^  ✔ ' "$LOG" || { show_log; todo "La revisión de la base no corrió"; }
  if [ "$HAVE_ENV" = "1" ]; then remote; else warn "Sin .env: no se revisa la base de S3."; fi
}

run_task
