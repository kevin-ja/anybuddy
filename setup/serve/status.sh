# Paso: Estado del servicio
#
# Por SSM: los contenedores (docker ps) y la memoria del EC2. Solo lee.
. "$(dirname "${BASH_SOURCE[0]}")/../common/step.sh"

body() {
  [ "$HAVE_ENV" = "1" ] || die "serve-status necesita .env."
  check_aws
  if ! find_instance; then warn "No hay un EC2 del servicio prendido."; return; fi
  ok "EC2: $INSTANCE_ID"
  spin "Leyendo el estado del EC2" ssm_run 'docker ps -a --filter name=anybuddy- --format "table {{.Names}}\t{{.Status}}"; echo; free -m' \
    || { cat "$WORK/ssm.out" >&2; todo "No se pudo leer el estado por SSM"; return; }
  sed 's/^/    /' "$WORK/ssm.out"
}

run_task
