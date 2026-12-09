# AWS: perfil, sesión y nombres que llevan la cuenta. Se carga con `.`; compatible con bash 3.2.
# shellcheck disable=SC2034  # los nombres se usan en los pasos que cargan este archivo

PROJECT="anybuddy"
REGION="${AWS_REGION:-us-east-2}"
STATE_BUCKET="$PROJECT-tfstate-$AWS_ACCOUNT_ID"
ARTIFACTS_BUCKET="$PROJECT-artifacts-$AWS_ACCOUNT_ID"
POLICY_NAME="iac-$PROJECT"
POLICY_FILE="$ROOT/infra/terraform/bootstrap/policies/$POLICY_NAME.json"
POLICIES_DIR="$ROOT/setup/logs/aws-policies"
OIDC_PROVIDER_ARN="arn:aws:iam::$AWS_ACCOUNT_ID:oidc-provider/token.actions.githubusercontent.com"

# El perfil manda: las llaves u otro perfil activos en la terminal podrían apuntar a otra cuenta.
use_profile() {
  unset AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY AWS_SESSION_TOKEN AWS_DEFAULT_PROFILE
  export AWS_PROFILE AWS_REGION="$REGION" AWS_PAGER=""
}

profile_exists() { env -u AWS_PROFILE aws configure list-profiles 2>/dev/null | grep -xF -- "$AWS_PROFILE" >/dev/null; }

whoami_aws() { aws sts get-caller-identity --query Account --output text; }

# Para los pasos que vienen después del 02: se detiene si la sesión no es de la cuenta de .env.
# Si la sesión venció, abre el navegador para renovarla (salvo con check).
check_aws() {
  local account
  have aws || die "Falta AWS CLI: corre primero $CREATE_COMMAND."
  profile_exists || die "No existe el perfil de AWS '$AWS_PROFILE': corre primero $CREATE_COMMAND."
  if ! spin "Comprobando la sesión de AWS" whoami_aws; then
    if [ "$SETUP_MODE" = "check" ]; then die "Sesión de AWS vencida o sin iniciar. Iníciala con: aws sso login --profile $AWS_PROFILE"; fi
    info "La sesión de AWS venció: se abre el navegador para iniciarla."
    aws sso login --profile "$AWS_PROFILE" || die "No se pudo iniciar sesión (ver el error arriba)."
    spin "Comprobando la sesión de AWS" whoami_aws || { show_log; die "AWS no respondió."; }
  fi
  account="$(tail -n 1 "$LOG")"
  [ "$account" = "$AWS_ACCOUNT_ID" ] \
    || die "El perfil '$AWS_PROFILE' es de la cuenta $account y .env dice AWS_ACCOUNT_ID=$AWS_ACCOUNT_ID. No se cambió nada."
  ok "AWS: cuenta $AWS_ACCOUNT_ID (perfil $AWS_PROFILE)"
}

bucket_exists() { aws s3api head-bucket --bucket "$1" --expected-bucket-owner "$AWS_ACCOUNT_ID"; }

oidc_provider_exists() { aws iam get-open-id-connect-provider --open-id-connect-provider-arn "$OIDC_PROVIDER_ARN"; }

# La política del repo con la cuenta y la región puestas, lista para pegar en IAM. Deja la ruta en RENDERED_POLICY.
RENDERED_POLICY="$POLICIES_DIR/$POLICY_NAME.json"
render_policy() {
  mkdir -p "$POLICIES_DIR" || return 1
  sed -e "s/ACCOUNT_ID/$AWS_ACCOUNT_ID/g" -e "s/REGION/$REGION/g" "$POLICY_FILE" > "$RENDERED_POLICY"
}

# ecr_image_for <repo> <sha> -> 0 si ECR tiene una imagen de ese commit o de uno posterior de main (la deja en
# OUT_TAG), 1 si no, 2 si el repo todavía no existe. build-app y build-ingest etiquetan cada imagen con su commit.
OUT_TAG=""
ecr_image_for() {
  local tag
  OUT_TAG=""
  if ! spin "Leyendo las imágenes de $1" aws ecr list-images --repository-name "$1" --filter tagStatus=TAGGED \
    --query 'imageIds[].imageTag' --output text; then
    grep -q RepositoryNotFoundException "$LOG" && return 2
    show_log; die "No se pudo leer el repo $1 de ECR."
  fi
  tr '\t' '\n' < "$LOG" > "$WORK/tags"
  while IFS= read -r tag; do
    case "$tag" in *[!0-9a-f]*|'') continue ;; esac
    [ "${#tag}" -eq 40 ] || continue
    if git -C "$ROOT" merge-base --is-ancestor "$2" "$tag" 2>/dev/null; then OUT_TAG="$tag"; return 0; fi
  done < "$WORK/tags"
  return 1
}
