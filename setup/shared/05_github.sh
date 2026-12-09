# Paso: Variables y secretos de GitHub
#
# Lo que leen los workflows: TFSTATE_BUCKET, el rol del sistema (AWS_ROLE_ARN_INGEST o _SERVE) y el secreto ENV_PROD,
# que junta los tres secretos de .env.prod con los valores que arma setup/. GitHub no deja leer un secreto: se guarda
# el hash de lo que se subió en setup/logs/ y se vuelve a subir si .env.prod cambió.
. "$(dirname "${BASH_SOURCE[0]}")/../common/step.sh"

HASH_FILE="$ROOT/setup/logs/env-prod.sha256"
ROLE_ARN="arn:aws:iam::$AWS_ACCOUNT_ID:role/$PROJECT-gha-$STACK"

# Lo que no es secreto sale de la cuenta y de valores fijos: igual sin importar qué sistema se creó primero.
build_env_prod() {
  cat <<EOF
APP_ENV=production
AWS_REGION=$REGION
VECTOR_DB_S3_BUCKET=$ARTIFACTS_BUCKET
VECTOR_DB_S3_PREFIX=vector_db
S3_INDEX_URI=s3://$ARTIFACTS_BUCKET/vector_db/chroma_storage.tar.gz
CHROMA_HOST=vector-db
CHROMA_PORT=8000
CHROMA_COLLECTION_NAME=reglamento_anyone_ai
MODELS_CACHE_DIR=/models
FASTAPI_URL=http://api:8000/chat
OPENAI_API_KEY=$OPENAI_API_KEY
DISCORD_BOT_TOKEN=$DISCORD_BOT_TOKEN
ALLOWED_CHANNELS=$ALLOWED_CHANNELS
EOF
}

VARS_PENDING=(); DO_SECRET=0
review() {
  local entry name problem
  VARS_PENDING=(); DO_SECRET=0
  check_github
  spin "Leyendo las variables de $REPO" gh variable list -R "$REPO" --json name,value --jq '.[] | "\(.name)=\(.value)"' \
    || { stop_if_offline; show_log; die "No se pudieron leer las variables."; }
  cp "$LOG" "$WORK/vars"
  for entry in "TFSTATE_BUCKET=$STATE_BUCKET" "$ROLE_VAR=$ROLE_ARN"; do
    name="${entry%%=*}"
    if grep -qxF "$entry" "$WORK/vars"; then ok "$name"
    elif grep -q "^$name=" "$WORK/vars"; then todo "$name: tiene otro valor"; VARS_PENDING+=("$entry")
    else todo "$name: falta"; VARS_PENDING+=("$entry"); fi
  done

  if [ ! -f "$ROOT/.env.prod" ]; then todo "ENV_PROD: falta .env.prod (cp .env.prod.example .env.prod)"; DO_SECRET=1; return; fi
  if ! env_prod_load "$ROOT/.env.prod"; then
    todo "ENV_PROD: .env.prod incompleto o con errores"
    for problem in "${ENV_PROBLEMS[@]}"; do echo "      $problem" >&2; done
    DO_SECRET=1; return
  fi
  ( umask 077 && build_env_prod > "$WORK/env_prod" ) || die "No se pudo armar ENV_PROD."
  spin "Leyendo los secretos de $REPO" gh secret list -R "$REPO" --json name --jq '.[].name' \
    || { stop_if_offline; show_log; die "No se pudieron leer los secretos."; }
  if ! grep -qxF ENV_PROD "$LOG"; then todo "ENV_PROD: falta"; DO_SECRET=1
  elif [ "$(cat "$HASH_FILE" 2>/dev/null)" != "$(sha256_of "$WORK/env_prod")" ]; then
    todo "ENV_PROD: no se sabe si está al día (cambió .env.prod, o se subió desde otra máquina)"; DO_SECRET=1
  else ok "ENV_PROD"; fi
}

apply() {
  local entry
  for entry in "${VARS_PENDING[@]}"; do
    task "Guardando ${entry%%=*}" "${entry%%=*}: ${entry#*=}" gh variable set "${entry%%=*}" -R "$REPO" --body "${entry#*=}" \
      || die "GitHub no aceptó ${entry%%=*}."
  done
  if [ "$DO_SECRET" -eq 1 ]; then
    [ -s "$WORK/env_prod" ] || die "Corrige .env.prod (arriba) y vuelve a correr $SETUP_COMMAND"
    # Por stdin: como argumento quedaría a la vista en la lista de procesos.
    gh secret set ENV_PROD -R "$REPO" < "$WORK/env_prod" >/dev/null 2>"$LOG" || { show_log; die "GitHub no aceptó ENV_PROD."; }
    ( umask 077 && sha256_of "$WORK/env_prod" > "$HASH_FILE" ) || die "No se pudo guardar el hash de ENV_PROD."
    ok "ENV_PROD: guardado ($(grep -c '=' "$WORK/env_prod") variables)"
  fi
}

run_step
