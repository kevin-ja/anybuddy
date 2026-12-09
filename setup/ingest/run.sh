# Paso: Correr la ingesta en GitHub
#
# Lanza ingest.yml sobre main (o espera la que ya esté en curso) y comprueba que la base de S3 se actualizó.
. "$(dirname "${BASH_SOURCE[0]}")/../common/step.sh"

KEY="vector_db/chroma_storage.tar.gz"

body() {
  local before after
  check_aws
  check_github
  before="$(aws s3api head-object --bucket "$ARTIFACTS_BUCKET" --key "$KEY" --query LastModified --output text 2>/dev/null)"
  if active_run ingest.yml; then info "Ya hay una ingesta en curso: se espera esa."; else dispatch_run ingest.yml; fi
  wait_run ingest.yml "$RUN_ID" || { todo "La ingesta no terminó bien"; return; }
  after="$(aws s3api head-object --bucket "$ARTIFACTS_BUCKET" --key "$KEY" --query LastModified --output text 2>/dev/null)"
  if [ -n "$after" ] && [ "$after" != "$before" ]; then ok "Base vectorial actualizada en S3 ($after)"
  else todo "La ingesta terminó, pero la base de S3 no cambió"; fi
}

run_task
