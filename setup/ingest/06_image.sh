# Paso: Imagen de la ingesta
#
# ECR tiene que tener la imagen de anybuddy-ingestion construida desde el último commit de main que cambió la ingesta
# (o uno posterior). Si no, lanza build-ingest.yml y espera; terminado, GitHub encadena solo ingest.yml.
. "$(dirname "${BASH_SOURCE[0]}")/../common/step.sh"

ECR_REPO="$PROJECT-ingestion"
# Las mismas rutas que disparan build-ingest.yml.
BUILD_PATHS="pipelines/ingestion packages/model_loader .dockerignore .github/workflows/build-ingest.yml"

review() {
  check_aws
  check_github
  # shellcheck disable=SC2086
  last_commit $BUILD_PATHS
  local rc=0
  ecr_image_for "$ECR_REPO" "$OUT_SHA" || rc=$?
  if [ "$rc" -eq 0 ]; then ok "Imagen: $ECR_REPO:${OUT_TAG:0:7} (al día con ${OUT_SHA:0:7})"
  elif [ "$rc" -eq 2 ]; then todo "Imagen: falta el repo $ECR_REPO (paso 04)"
  elif active_run build-ingest.yml; then todo "Imagen: build-ingest está corriendo"
  else todo "Imagen: falta la de ${OUT_SHA:0:7} o una posterior"; fi
}

apply() {
  if ! active_run build-ingest.yml; then dispatch_run build-ingest.yml; fi
  wait_run build-ingest.yml "$RUN_ID" || die "No se construyó la imagen."
}

run_step
