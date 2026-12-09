# Paso: Destruir el sistema
#
# terraform destroy del stack del sistema (infra/terraform/ingest o serve) y su variable de rol en GitHub. No toca la
# base (bucket del estado y proveedor OIDC), TFSTATE_BUCKET ni ENV_PROD: los comparte el otro sistema. Si un workflow
# del sistema está corriendo, se detiene: destruir a la mitad de un deploy deja todo a medio hacer.
. "$(dirname "${BASH_SOURCE[0]}")/../common/step.sh"

# Workflows que usan la infra de cada sistema.
case "$STACK" in
  ingest) WORKFLOWS="build-ingest.yml ingest.yml" ;;
  serve)  WORKFLOWS="build-app.yml deploy-app.yml deploy-db-vector.yml" ;;
esac

delete_role_var() {
  spin "Leyendo las variables de $REPO" gh variable list -R "$REPO" --json name --jq '.[].name' \
    || { stop_if_offline; show_log; die "No se pudieron leer las variables."; }
  if grep -qxF "$ROLE_VAR" "$LOG"; then
    task "Borrando $ROLE_VAR" "$ROLE_VAR: borrada" gh variable delete "$ROLE_VAR" -R "$REPO" || die "GitHub no borró $ROLE_VAR."
  else
    ok "$ROLE_VAR: ya no estaba"
  fi
}

body() {
  local wf rc
  check_aws
  check_github
  check_terraform
  for wf in $WORKFLOWS; do
    if active_run "$wf"; then die "$wf está corriendo (https://github.com/$REPO/actions/runs/$RUN_ID). Espera a que termine."; fi
  done
  if ! spin "Buscando el bucket $STATE_BUCKET" bucket_exists "$STATE_BUCKET" || [ ! -f "$ROOT/$TF_ROOT/$STACK/backend.hcl" ]; then
    ok "Infra de $STACK: no hay base, no hay nada que destruir"
  else
    tf_init_stack "$STACK"
    spin "Leyendo el estado de $STACK" tf "$STACK" state list || { show_log; die "No se pudo leer el estado de $STACK."; }
    if [ ! -s "$LOG" ]; then
      ok "Infra de $STACK: ya estaba destruida"
    else
      tf_plan "$STACK" -destroy
      rc=$?
      if [ "$rc" -eq 2 ]; then
        info "Se destruye:"
        show_plan "$STACK"
        tf_apply "$STACK"
      fi
      ok "Infra de $STACK: destruida"
    fi
  fi
  delete_role_var
}

run_task
