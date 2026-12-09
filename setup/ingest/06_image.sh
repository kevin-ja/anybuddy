# Paso: Imagen de la ingesta
#
# ECR tiene que tener la imagen de anybuddy-ingestion construida desde el último commit de main que cambió la ingesta
# (o uno posterior). Si no, lanza build-ingest.yml y espera; terminado, GitHub encadena solo ingest.yml.
. "$(dirname "${BASH_SOURCE[0]}")/../common/step.sh"

ECR_REPO="$PROJECT-ingestion"
# Las mismas rutas que disparan build-ingest.yml.
BUILD_PATHS="pipelines/ingestion packages/model_loader .dockerignore .github/workflows/build-ingest.yml"

# 0 si algún tag de ECR es ese commit o uno posterior de main.
image_is_current() {
  local tag
  while IFS= read -r tag; do
    case "$tag" in *[!0-9a-f]*|'') continue ;; esac
    [ "${#tag}" -eq 40 ] || continue
    if git -C "$ROOT" merge-base --is-ancestor "$1" "$tag" 2>/dev/null; then echo "$tag"; return 0; fi
  done < "$WORK/tags"
  return 1
}

review() {
  local found
  check_aws
  check_github
  # shellcheck disable=SC2086
  last_commit $BUILD_PATHS
  spin "Leyendo las imágenes de $ECR_REPO" aws ecr list-images --repository-name "$ECR_REPO" --filter tagStatus=TAGGED \
    --query 'imageIds[].imageTag' --output text || { show_log; die "No se pudo leer ECR (¿corrió el paso 04?)."; }
  tr '\t' '\n' < "$LOG" > "$WORK/tags"
  if found="$(image_is_current "$OUT_SHA")"; then ok "Imagen: $ECR_REPO:${found:0:7} (al día con ${OUT_SHA:0:7})"
  elif active_run build-ingest.yml; then todo "Imagen: build-ingest está corriendo"
  else todo "Imagen: falta la de ${OUT_SHA:0:7} o una posterior"; fi
}

apply() {
  if ! active_run build-ingest.yml; then dispatch_run build-ingest.yml; fi
  wait_run build-ingest.yml "$RUN_ID" || die "No se construyó la imagen."
}

run_step
