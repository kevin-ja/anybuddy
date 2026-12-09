# Paso: Primera ingesta
#
# La base vectorial (vector_db/chroma_storage.tar.gz) tiene que estar en el bucket de la ingesta. Si hay una ingesta
# en curso (p. ej. la que encadenó el paso 06), la espera; si no hay base, lanza ingest.yml.
. "$(dirname "${BASH_SOURCE[0]}")/../common/step.sh"

KEY="vector_db/chroma_storage.tar.gz"

db_exists() { aws s3api head-object --bucket "$ARTIFACTS_BUCKET" --key "$KEY" --query LastModified --output text; }

DO_WAIT=0
review() {
  DO_WAIT=0
  check_aws
  check_github
  if active_run ingest.yml; then todo "Base vectorial: hay una ingesta en curso"; DO_WAIT=1; return; fi
  if spin "Buscando la base en s3://$ARTIFACTS_BUCKET/$KEY" db_exists; then ok "Base vectorial: en S3 (del $(tail -n 1 "$LOG"))"
  else todo "Base vectorial: no está en S3"; fi
}

# Recién terminado build-ingest, GitHub tarda unos segundos en crear la ingesta encadenada.
wait_chained() {
  local n=0
  while [ "$n" -lt 6 ]; do
    active_run ingest.yml && return 0
    sleep 10; n=$((n + 1))
  done
  return 1
}

apply() {
  if [ "$DO_WAIT" -eq 0 ] && ! wait_chained; then dispatch_run ingest.yml; fi
  wait_run ingest.yml "$RUN_ID" || die "La ingesta no terminó bien."
}

run_step
