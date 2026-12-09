# Paso: Prueba de la ingesta
#
# Prueba lo que dejó la ingesta en AWS, sin correr nada en tu máquina:
# 1. La última corrida de ingest.yml en main terminó bien.
# 2. La base de S3 es más nueva que el último cambio del faqs.txt en main.
# 3. El .tar.gz de S3 se abre y trae la base de Chroma (chroma.sqlite3).
# Que la base responda bien lo prueba make serve-test, con las preguntas reales al bot.
. "$(dirname "${BASH_SOURCE[0]}")/../common/step.sh"

FAQS="pipelines/ingestion/knowledge_base/faqs.txt"
KEY="vector_db/chroma_storage.tar.gz"

# A ISO 8601 en UTC, comparable como texto.
utc() { date -u -j -f '%Y-%m-%dT%H:%M:%S%z' "$(printf '%s' "$1" | sed -E 's/\.[0-9]+//; s/Z$/+0000/; s/([+-][0-9]{2}):([0-9]{2})$/\1\2/')" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null \
  || date -u -d "$1" +%Y-%m-%dT%H:%M:%SZ; }

last_run() {
  local id status conclusion
  spin "Buscando la última corrida de ingest.yml" gh run list -R "$REPO" -w ingest.yml -b "$WORKFLOW_REF" -L 1 \
    --json databaseId,status,conclusion --jq '.[] | "\(.databaseId) \(.status) \(.conclusion)"' \
    || { stop_if_offline; show_log; todo "No se pudieron leer las corridas de ingest.yml"; return; }
  read -r id status conclusion < <(tail -n 1 "$LOG")
  if [ -z "$id" ]; then todo "ingest.yml: nunca corrió en main (make ingest-create)"
  elif [ "$status" != "completed" ]; then todo "ingest.yml: está corriendo (https://github.com/$REPO/actions/runs/$id). Espera a que termine"
  elif [ "$conclusion" = "success" ]; then ok "ingest.yml: la última corrida terminó bien"
  else todo "ingest.yml: la última corrida terminó en $conclusion (https://github.com/$REPO/actions/runs/$id)"; fi
}

fresh() {
  local s3 commit
  spin "Buscando la base en s3://$ARTIFACTS_BUCKET/$KEY" aws s3api head-object --bucket "$ARTIFACTS_BUCKET" --key "$KEY" \
    --query LastModified --output text || { todo "Base de S3: no existe (make ingest-create)"; return 1; }
  s3="$(utc "$(tail -n 1 "$LOG")")"
  spin "Trayendo main de GitHub" git -C "$ROOT" fetch --quiet origin "$WORKFLOW_REF" || { show_log; todo "No se pudo traer main"; return 0; }
  commit="$(utc "$(git -C "$ROOT" log -1 --format=%cI "origin/$WORKFLOW_REF" -- "$FAQS")")"
  if [[ "$s3" > "$commit" ]]; then ok "Base de S3 ($s3) más nueva que el último cambio del faqs.txt ($commit)"
  else todo "Base de S3 ($s3) más vieja que el último cambio del faqs.txt ($commit): make ingest-run"; fi
}

list_tar() { aws s3 cp "s3://$ARTIFACTS_BUCKET/$KEY" - | tar -tzf -; }

contents() {
  if ! spin "Abriendo la base de S3" list_tar; then show_log; todo "Base de S3: el .tar.gz no se pudo abrir"; return; fi
  if grep -qE '^(\./)?chroma_storage/chroma\.sqlite3$' "$LOG"; then ok "Base de S3: trae chroma_storage/chroma.sqlite3"
  else todo "Base de S3: el .tar.gz no trae chroma_storage/chroma.sqlite3"; fi
}

body() {
  check_aws
  check_github
  last_run
  fresh && contents
}

run_task
