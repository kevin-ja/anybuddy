# Lee y valida .env: la configuración del setup y los tres secretos que sube a GitHub. No se ejecuta: se lee línea
# por línea y solo se aceptan claves conocidas. Compatible con bash 3.2.

CONFIG_KEYS="AWS_SSO_START_URL AWS_SSO_REGION AWS_ACCOUNT_ID AWS_ROLE_NAME AWS_PROFILE AWS_REGION GITHUB_REPO"
SECRET_KEYS="OPENAI_API_KEY DISCORD_BOT_TOKEN ALLOWED_CHANNELS"
ENV_KEYS="$CONFIG_KEYS $SECRET_KEYS"
# No van en .env: las arma setup/ (05_github.sh).
ENV_PROD_BUILT="AWS_REGION VECTOR_DB_S3_BUCKET VECTOR_DB_S3_PREFIX S3_INDEX_URI CHROMA_HOST CHROMA_PORT
CHROMA_COLLECTION_NAME MODELS_CACHE_DIR FASTAPI_URL"
ENV_PROBLEMS=()

env_matches() { printf '%s\n' "$1" | grep -E "$2" >/dev/null; }

# env_valid <clave> <valor> -> 0 si sirve; si no, escribe el motivo.
env_valid() {
  case "$1" in
    AWS_SSO_START_URL) env_matches "$2" '^https://[A-Za-z0-9._/-]+$' || { echo "debe ser una URL https://…"; return 1; } ;;
    AWS_SSO_REGION)    env_matches "$2" '^[a-z]{2}(-[a-z]+)+-[0-9]+$' || { echo "debe ser una región, p. ej. us-east-1"; return 1; } ;;
    AWS_ACCOUNT_ID)    env_matches "$2" '^[0-9]{12}$' || { echo "debe tener 12 dígitos"; return 1; } ;;
    AWS_ROLE_NAME)     env_matches "$2" '^[A-Za-z0-9+=,.@_-]+$' || { echo "no es un nombre de rol válido"; return 1; } ;;
    AWS_PROFILE)       env_matches "$2" '^[A-Za-z0-9._-]+$' || { echo "solo letras, números, punto, guion y guion bajo"; return 1; } ;;
    # Los workflows fijan us-east-2.
    AWS_REGION)        [ "$2" = "us-east-2" ] || { echo "debe ser us-east-2 (los workflows la fijan)"; return 1; } ;;
    GITHUB_REPO)       env_matches "$2" '^[A-Za-z0-9-]+/[A-Za-z0-9._-]+$' || { echo "debe tener la forma usuario/repo"; return 1; } ;;
    OPENAI_API_KEY)    env_matches "$2" '^sk-[A-Za-z0-9_-]{20,}$' || { echo "no parece una clave de OpenAI (empieza con sk-)"; return 1; } ;;
    DISCORD_BOT_TOKEN) env_matches "$2" '^[A-Za-z0-9_.-]{50,}$' || { echo "no parece un token de bot de Discord"; return 1; } ;;
  esac
}

env_problem() { ENV_PROBLEMS+=("$(printf '%-24s %s' "$1" "$2")"); }

# env_load <archivo> <obligatorias…> -> exporta las claves. Deja todos los problemas en ENV_PROBLEMS.
env_load() {
  local file="$1" keys="$ENV_KEYS" line key value reason n=0 seen=" "
  shift
  ENV_PROBLEMS=()
  # Manda el archivo: lo que hubiera en la terminal no cuenta.
  for key in $keys; do unset "$key"; done
  while IFS= read -r line || [ -n "$line" ]; do
    n=$((n + 1))
    line="${line%$'\r'}"
    line="$(printf '%s' "$line" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')"
    case "$line" in ''|'#'*) continue ;; esac
    key="$(printf '%s\n' "$line" | sed -nE 's/^([A-Za-z_][A-Za-z0-9_]*)[[:space:]]*=.*$/\1/p')"
    if [ -z "$key" ]; then env_problem "línea $n" "debe tener la forma CLAVE=valor"; continue; fi
    if env_matches "$key" '^AWS_(ACCESS_KEY_ID|SECRET_ACCESS_KEY|SESSION_TOKEN)$'; then
      env_problem "$key" "es una credencial de AWS: bórrala (a AWS se entra por SSO, en el navegador)"
      continue
    fi
    case " $(printf '%s' "$keys" | tr '\n' ' ') " in
      *" $key "*) ;;
      *)
        if case " $(printf '%s' "$ENV_PROD_BUILT" | tr '\n' ' ') " in *" $key "*) true ;; *) false ;; esac; then
          env_problem "$key" "no va en .env: la arma setup/. Bórrala"
        else
          env_problem "$key" "no se reconoce (ver .env.example)"
        fi
        continue ;;
    esac
    case "$seen" in *" $key "*) env_problem "$key" "está repetida"; continue ;; esac
    seen="$seen$key "
    value="$(printf '%s\n' "${line#*=}" | sed -E -e 's/[[:space:]]+#.*$//' -e 's/^[[:space:]]+//' -e "s/^\"(.*)\"\$/\\1/" -e "s/^'(.*)'\$/\\1/")"
    # El portal suele copiarse con "#" o "/" al final.
    if [ "$key" = "AWS_SSO_START_URL" ]; then value="$(printf '%s' "$value" | sed -e 's/[#/]*$//')"; fi
    printf -v "$key" '%s' "$value"
    export "${key?}"
    case "$value" in
      ''|*'<'*'>'*) ;;
      # El motivo nunca incluye el valor: algunos son secretos.
      *) reason="$(env_valid "$key" "$value")" || env_problem "$key" "$reason" ;;
    esac
  done < "$file"
  for key in "$@"; do
    value="${!key}"
    case "$value" in ''|*'<'*'>'*) env_problem "$key" "falta" ;; esac
  done
  [ ${#ENV_PROBLEMS[@]} -eq 0 ]
}
