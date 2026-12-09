# Paso: Imágenes de la api y el bot
#
# ECR tiene que tener anybuddy-api y anybuddy-bot construidas desde el último commit de main que cambió cada una (o uno
# posterior). Si falta alguna, lanza build-app.yml, que a mano construye las dos, y espera; terminado, GitHub
# encadena solo deploy-app.yml.
. "$(dirname "${BASH_SOURCE[0]}")/../common/step.sh"

# Las mismas rutas que build-app.yml usa para decidir qué reconstruir.
API_PATHS="apps/api packages/model_loader .dockerignore .github/workflows/build-app.yml"
BOT_PATHS="apps/bot .dockerignore .github/workflows/build-app.yml"

# image <servicio> <rutas…>
image() {
  local service="$1"
  shift
  local rc=0
  last_commit "$@"
  ecr_image_for "$PROJECT-$service" "$OUT_SHA" || rc=$?
  case "$rc" in
    0) ok "Imagen $service: ${OUT_TAG:0:7} (al día con ${OUT_SHA:0:7})" ;;
    2) todo "Imagen $service: falta el repo $PROJECT-$service (paso 04)" ;;
    *) todo "Imagen $service: falta la de ${OUT_SHA:0:7} o una posterior" ;;
  esac
}

review() {
  check_aws
  check_github
  # shellcheck disable=SC2086
  image api $API_PATHS
  # shellcheck disable=SC2086
  image bot $BOT_PATHS
}

apply() {
  if ! active_run build-app.yml; then dispatch_run build-app.yml; fi
  wait_run build-app.yml "$RUN_ID" || die "No se construyeron las imágenes."
}

run_step
