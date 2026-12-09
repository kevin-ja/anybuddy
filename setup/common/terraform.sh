# Terraform: variables, init, plan y apply. Se carga con `.`; compatible con bash 3.2.

TERRAFORM_MIN="1.10"   # use_lockfile del backend lo exige
TF_ROOT="infra/terraform"

# Los datos de .env llegan a Terraform como TF_VAR_*, solo dentro de este proceso.
export TF_VAR_aws_region="$REGION" TF_VAR_project="$PROJECT" TF_VAR_github_repo="$GITHUB_REPO"
# Variables de la terminal que cambiarían lo que hace Terraform.
unset TF_WORKSPACE TF_DATA_DIR TF_CLI_ARGS TF_CLI_ARGS_init TF_CLI_ARGS_plan TF_CLI_ARGS_apply TF_CLI_ARGS_output
export TF_IN_AUTOMATION=1

# Recursos que guardan datos: un plan que los borre o reemplace se detiene siempre (destroy tiene su propio camino).
PROTECTED_TYPES="aws_s3_bucket"

# tf <stack> <args…>, con <stack> = bootstrap | ingest | serve
tf() {
  local stack="$1"
  shift
  terraform -chdir="$ROOT/$TF_ROOT/$stack" "$@"
}

check_terraform() {
  local version
  have terraform || die "Falta Terraform: corre primero $CREATE_COMMAND."
  version="$(terraform version | awk 'NR == 1 {sub(/^v/, "", $2); print $2}')"
  version_ge "$version" "$TERRAFORM_MIN" || die "Terraform es $version y se necesita >= $TERRAFORM_MIN."
}

# version_ge A B -> 0 si A >= B
version_ge() {
  awk -v a="$1" -v b="$2" 'BEGIN {
    n = split(a, x, "."); m = split(b, y, "."); max = (n > m) ? n : m
    for (i = 1; i <= max; i++) {
      if (x[i] + 0 > y[i] + 0) exit 0
      if (x[i] + 0 < y[i] + 0) exit 1
    }
    exit 0 }'
}

# Dónde guarda su estado cada stack. Lo escribe el paso 03; los workflows de deploy leen la key de serve.
state_key() {
  case "$1" in
    bootstrap) echo "bootstrap/terraform.tfstate" ;;
    *)         echo "tfstate/$1.tfstate" ;;
  esac
}

backend_hcl_text() {
  printf 'bucket       = "%s"\nkey          = "%s"\nregion       = "%s"\nuse_lockfile = true\n' \
    "$STATE_BUCKET" "$(state_key "$1")" "$REGION"
}

# tf_init <stack> [opciones de init]
tf_init() {
  local stack="$1"
  shift
  spin "Preparando Terraform en $stack" tf "$stack" init -input=false "$@" \
    || { show_log; die "No se pudo preparar Terraform en $stack (ver el error arriba)."; }
}

# ingest y serve guardan el estado en el bucket de la base.
tf_init_stack() {
  [ -f "$ROOT/$TF_ROOT/$1/backend.hcl" ] || die "Falta $TF_ROOT/$1/backend.hcl: corre primero $CREATE_COMMAND (paso 03)."
  tf_init "$1" -reconfigure -backend-config=backend.hcl
}

# tf_plan <stack> [opciones] -> 0 sin cambios, 2 con cambios (quedan en $WORK/plan). Si falla, se detiene.
# Con check no bloquea el estado: solo lee.
tf_plan() {
  local stack="$1" rc lock="true"
  shift
  if [ "$SETUP_MODE" = "check" ]; then lock="false"; fi
  spin "Calculando los cambios de $stack" tf "$stack" plan -input=false -lock="$lock" -lock-timeout=2m \
    -detailed-exitcode -out="$WORK/plan" "$@"
  rc=$?
  case "$rc" in
    0|2) return "$rc" ;;
    *) show_log; die "No se pudieron calcular los cambios de $stack (ver el error arriba)." ;;
  esac
}

# Muestra el plan: solo la lista si todo es nuevo, o completo si toca algo que ya existe. Queda en $WORK/plan.txt.
show_plan() {
  tf "$1" show -no-color "$WORK/plan" > "$WORK/plan.txt" || die "No se pudo leer el plan de $1."
  if [ -n "$SETUP_LOG" ]; then redact < "$WORK/plan.txt" | sed 's/^/    | /' >> "$SETUP_LOG"; fi
  if grep -E '^  # .* (will be updated|must be replaced|will be destroyed|is tainted)' "$WORK/plan.txt" >/dev/null; then
    cat "$WORK/plan.txt"
  else
    grep -E '^  # ' "$WORK/plan.txt"
    grep -E '^Plan:' "$WORK/plan.txt" | sed 's/^/  /'
  fi
}

# Crear o actualizar sigue (lo cubre la confirmación inicial); reemplazar o destruir pregunta; tocar datos se detiene.
approve_plan() {
  local destroys='(must be replaced|will be destroyed|is tainted)' types
  types="$(printf '%s' "$PROTECTED_TYPES" | tr -s '[:space:]' '|')"
  if grep -E "^  # (module\.[^ ]+\.)?($types)\.[^ ]+ $destroys" "$WORK/plan.txt" >&2; then
    die "El plan de $1 borraría un bucket (arriba). No se aplicó nada: revisa el cambio antes de continuar."
  fi
  grep -E "^  # .* $destroys" "$WORK/plan.txt" >/dev/null || return 0
  echo
  warn "ATENCIÓN: el plan de $1 DESTRUYE o REEMPLAZA recursos que ya existen:"
  grep -E "^  # .* $destroys" "$WORK/plan.txt"
  echo
  confirm "¿Aplicarlo?" || die "No se aplicó $1."
}

# Deja pasar solo qué recurso empieza y cuál termina.
tf_lines() {
  awk '
    /: (Creating|Modifying|Destroying)\.\.\./          { sub(/ \[id=.*/, ""); print "  → " $0; fflush(); next }
    / (complete after|completed after) /               { sub(/ \[id=.*/, ""); print "  ✔ " $0; fflush(); next }
    /^(Apply|Destroy) complete!/                       { print "  ✔ " $0; fflush() }'
}

# Aplica exactamente el plan mostrado.
tf_apply() {
  live tf_lines tf "$1" apply -input=false -no-color -lock-timeout=2m "$WORK/plan" \
    || { show_log; die "Terraform falló en $1 (ver el error arriba)."; }
}

# tf_output <stack> <nombre> -> deja el valor en OUT. Sin infraestructura, `output` puede devolver un aviso.
OUT=""
tf_output() {
  spin "Leyendo $2" tf "$1" output -raw "$2" || return 1
  OUT="$(tail -n 1 "$LOG")"
  case "$OUT" in ''|*Warning*|*'No outputs'*) return 1 ;; esac
}
