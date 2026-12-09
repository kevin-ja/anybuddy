# Paso: Base compartida (estado de Terraform y OIDC)
#
# infra/terraform/bootstrap/: el bucket del estado y el proveedor OIDC de GitHub. La primera vez corre con estado
# local y después lo sube al bucket que acaba de crear. Si el bucket ya existe (otra máquina, otro ingeniero), solo
# escribe los archivos que dicen dónde está el estado. Si la cuenta ya tiene un proveedor OIDC de otro proyecto, lo
# reutiliza en vez de crear otro: AWS admite uno solo.
. "$(dirname "${BASH_SOURCE[0]}")/../common/step.sh"

BOOT="$ROOT/$TF_ROOT/bootstrap"
OIDC_ADDRESS="aws_iam_openid_connect_provider.github[0]"

bootstrap_backend_text() {
  printf 'terraform {\n  backend "s3" {\n    bucket       = "%s"\n    key          = "%s"\n    region       = "%s"\n    use_lockfile = true\n  }\n}\n' \
    "$STATE_BUCKET" "$(state_key bootstrap)" "$REGION"
}

# backend_file <stack> -> ruta del archivo que dice dónde está su estado
backend_file() {
  case "$1" in
    bootstrap) echo "$BOOT/backend.tf" ;;
    *)         echo "$ROOT/$TF_ROOT/$1/backend.hcl" ;;
  esac
}

backend_text() {
  case "$1" in
    bootstrap) bootstrap_backend_text ;;
    *)         backend_hcl_text "$1" ;;
  esac
}

backend_ok() { [ "$(cat "$(backend_file "$1")" 2>/dev/null)" = "$(backend_text "$1")" ]; }

DO_BUCKET=0; DO_OIDC=0
review() {
  local stack
  DO_BUCKET=0; DO_OIDC=0
  check_aws
  check_terraform
  if spin "Buscando el bucket $STATE_BUCKET" bucket_exists "$STATE_BUCKET"; then ok "Bucket del estado: $STATE_BUCKET"
  else todo "Bucket del estado: no existe"; DO_BUCKET=1; fi
  if spin "Buscando el proveedor OIDC de GitHub" oidc_provider_exists; then ok "Proveedor OIDC de GitHub: existe"
  else todo "Proveedor OIDC de GitHub: no existe"; DO_OIDC=1; fi
  for stack in bootstrap ingest serve; do
    if backend_ok "$stack"; then ok "${TF_ROOT}/$stack: sabe dónde está su estado"
    else todo "${TF_ROOT}/$stack: falta el archivo que dice dónde está su estado"; fi
  done
}

write_backend() {
  local file
  file="$(backend_file "$1")"
  if [ -f "$file" ] && ! backend_ok "$1"; then cp -p "$file" "$file.anterior.$(date +%Y%m%d%H%M%S)"; fi
  backend_text "$1" > "$file" || die "No se pudo escribir ${file#"$ROOT"/}."
}

# Con estado local (primera vez, o una corrida anterior que se cortó antes de subirlo) hay que migrarlo al bucket.
init_remote() {
  write_backend bootstrap
  if [ -s "$BOOT/terraform.tfstate" ]; then
    tf_init bootstrap -migrate-state -force-copy
    rm -f "$BOOT/terraform.tfstate" "$BOOT/terraform.tfstate.backup"
    ok "Estado de la base: subido al bucket"
  else
    tf_init bootstrap -reconfigure
  fi
}

# Crear el proveedor solo si es nuestro (ya está en el estado) o si la cuenta no tiene ninguno. Si lo creó otro
# proyecto, Terraform lo dejaría de lado; si lo decidiera al revés, lo borraría.
decide_oidc() {
  local create=true
  if ! spin "Buscando el proveedor OIDC en el estado" tf bootstrap state list || ! grep -qxF "$OIDC_ADDRESS" "$LOG"; then
    if spin "Buscando el proveedor OIDC en la cuenta" oidc_provider_exists; then
      create=false
      info "La cuenta ya tiene un proveedor OIDC de GitHub de otro proyecto: se reutiliza."
    fi
  fi
  export TF_VAR_create_github_oidc_provider="$create"
}

plan_and_apply() {
  decide_oidc
  if tf_plan bootstrap; then return 0; fi
  info "Cambios en la base:"
  show_plan bootstrap
  approve_plan bootstrap
  tf_apply bootstrap
}

apply() {
  local stack
  if [ "$DO_BUCKET" -eq 1 ]; then
    # Sin bucket no hay dónde guardar el estado: se crea con estado local y después se sube.
    rm -f "$BOOT/backend.tf"
    tf_init bootstrap -reconfigure
    plan_and_apply
    init_remote
  else
    init_remote
    if [ "$DO_OIDC" -eq 1 ]; then plan_and_apply; fi
  fi
  for stack in ingest serve; do
    backend_ok "$stack" || { write_backend "$stack"; ok "${TF_ROOT}/$stack/backend.hcl escrito"; }
  done
}

run_step
