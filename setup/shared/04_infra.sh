# Paso: Infra del sistema
#
# El stack de Terraform del sistema (infra/terraform/ingest o serve): muestra el plan y lo aplica. Sin cambios
# pendientes, no hace nada.
. "$(dirname "${BASH_SOURCE[0]}")/../common/step.sh"

DO_APPLY=0
review() {
  local rc
  DO_APPLY=0
  check_aws
  check_terraform
  if ! spin "Buscando el bucket $STATE_BUCKET" bucket_exists "$STATE_BUCKET" || [ ! -f "$ROOT/$TF_ROOT/$STACK/backend.hcl" ]; then
    todo "Infra de $STACK: falta la base (paso 03)"
    return
  fi
  # El rol de GitHub del stack necesita el proveedor: sin él, el plan falla.
  if ! spin "Buscando el proveedor OIDC de GitHub" oidc_provider_exists; then
    todo "Infra de $STACK: falta el proveedor OIDC (paso 03)"
    return
  fi
  tf_init_stack "$STACK"
  tf_plan "$STACK"
  rc=$?
  if [ "$rc" -eq 0 ]; then ok "Infra de $STACK: al día"; return; fi
  tf "$STACK" show -no-color "$WORK/plan" > "$WORK/plan.txt" 2>/dev/null
  todo "Infra de $STACK: $(grep -E '^Plan:' "$WORK/plan.txt" | sed 's/^Plan: //')"
  DO_APPLY=1
}

apply() {
  [ "$DO_APPLY" -eq 1 ] || die "Falta la base: el paso 03 no quedó completo."
  info "Cambios en $TF_ROOT/$STACK:"
  show_plan "$STACK"
  approve_plan "$STACK"
  tf_apply "$STACK"
}

run_step
