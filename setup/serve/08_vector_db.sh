# Paso: Base vectorial en el EC2
#
# Chroma tiene que tener la base en /data/chroma_storage del EC2. El primer deploy la baja sola si ya está en S3;
# si no estaba, se instala con deploy-db-vector.yml. Si tampoco está en S3, hay que correr primero la ingesta.
. "$(dirname "${BASH_SOURCE[0]}")/../common/step.sh"

KEY="vector_db/chroma_storage.tar.gz"
DB_FILE="/data/chroma_storage/chroma.sqlite3"

review() {
  check_aws
  check_github
  check_box || return
  if active_run deploy-db-vector.yml; then todo "Base vectorial: deploy-db-vector está corriendo"; return; fi
  if ! spin "Buscando la base en el EC2" ssm_run "test -s $DB_FILE && echo DB ok || echo DB falta"; then
    cat "$WORK/ssm.out" >&2; todo "No se pudo revisar el EC2 por SSM"; return
  fi
  if [ "$(ssm_value DB)" = "ok" ]; then ok "Base vectorial: en el EC2"; else todo "Base vectorial: no está en el EC2"; fi
}

apply() {
  [ -n "$INSTANCE_ID" ] || die "No hay EC2: falta el paso 04."
  if ! active_run deploy-db-vector.yml; then
    spin "Buscando la base en S3" aws s3api head-object --bucket "$ARTIFACTS_BUCKET" --key "$KEY" \
      || die "La base todavía no está en S3: corre primero make ingest-create y vuelve a correr $SETUP_COMMAND"
    dispatch_run deploy-db-vector.yml
  fi
  wait_run deploy-db-vector.yml "$RUN_ID" || die "No se instaló la base vectorial."
}

run_step
