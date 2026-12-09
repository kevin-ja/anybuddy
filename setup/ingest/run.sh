# Paso: Correr la ingesta en GitHub
#
# Produce la base vectorial en S3. Si la imagen de ECR no está al día con el último commit de main que cambió la
# ingesta, lanza build-ingest.yml y GitHub encadena solo ingest.yml; si está al día, lanza ingest.yml directo. Si ya
# hay una corriendo, espera esa. Al final comprueba que la base de S3 cambió.
. "$(dirname "${BASH_SOURCE[0]}")/../common/step.sh"

KEY="vector_db/chroma_storage.tar.gz"
ECR_REPO="$PROJECT-ingestion"
# Las mismas rutas que disparan build-ingest.yml.
BUILD_PATHS="pipelines/ingestion packages/model_loader .dockerignore .github/workflows/build-ingest.yml"

s3_date() { aws s3api head-object --bucket "$ARTIFACTS_BUCKET" --key "$KEY" --query LastModified --output text 2>/dev/null; }

# Deja en RUN_ID la ingesta a esperar: la que encadena el build, o una lanzada a mano. 1 si algo falló.
start_ingest() {
  local rc=0
  # shellcheck disable=SC2086
  last_commit $BUILD_PATHS
  ecr_image_for "$ECR_REPO" "$OUT_SHA" || rc=$?
  if [ "$rc" -eq 2 ]; then todo "Falta el repo $ECR_REPO: corre primero make ingest-create"; return 1; fi
  if [ "$rc" -eq 0 ]; then
    ok "Imagen: $ECR_REPO:${OUT_TAG:0:7} (al día con ${OUT_SHA:0:7})"
    dispatch_run ingest.yml
    return 0
  fi
  info "La imagen no está al día con ${OUT_SHA:0:7}: se construye primero."
  if ! active_run build-ingest.yml; then dispatch_run build-ingest.yml; fi
  wait_run build-ingest.yml "$RUN_ID" || { todo "No se construyó la imagen"; return 1; }
  # Terminado el build, GitHub encadena ingest.yml; si no aparece, se lanza a mano.
  chained_run ingest.yml || dispatch_run ingest.yml
}

body() {
  local before after
  check_aws
  check_github
  before="$(s3_date)"
  if active_run ingest.yml; then info "Ya hay una ingesta en curso: se espera esa."
  else start_ingest || return; fi
  wait_run ingest.yml "$RUN_ID" || { todo "La ingesta no terminó bien"; return; }
  after="$(s3_date)"
  if [ -n "$after" ] && [ "$after" != "$before" ]; then ok "Base vectorial actualizada en S3 ($after)"
  else todo "La ingesta terminó, pero la base de S3 no cambió"; fi
}

run_task
