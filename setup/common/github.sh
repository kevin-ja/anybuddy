# GitHub: sesión y repo. Se carga con `.`; compatible con bash 3.2.

REPO="$GITHUB_REPO"

unset GH_PROMPT_DISABLED GITHUB_TOKEN GH_TOKEN   # gh usa su propia sesión
export GH_PAGER="cat"

github() { gh api --hostname github.com "$@"; }

stop_if_offline() {
  if grep -iE 'error connecting|could not resolve|no such host|timeout|timed out|HTTP 5[0-9][0-9]|rate limit' "$LOG" >/dev/null; then
    show_log
    die "GitHub no respondió. Revisa tu conexión y vuelve a intentarlo."
  fi
}

# Sesión iniciada y repo administrable por esa cuenta.
check_github() {
  local login admin
  have gh || die "Falta GitHub CLI: corre primero $CREATE_COMMAND."
  spin "Comprobando tu sesión de GitHub" github user --jq .login || { stop_if_offline; die "No hay sesión de GitHub: corre primero $CREATE_COMMAND."; }
  login="$(tail -n 1 "$LOG")"
  spin "Buscando $REPO en GitHub" github "repos/$REPO" --jq '.permissions.admin' \
    || { stop_if_offline; die "$REPO no existe o la cuenta $login no puede verlo. Revisa GITHUB_REPO en .env."; }
  admin="$(tail -n 1 "$LOG")"
  [ "$admin" = "true" ] || die "La cuenta $login no administra $REPO. Usa tu fork (GITHUB_REPO en .env) o cambia de cuenta: gh auth login"
  ok "GitHub: $REPO (cuenta $login)"
}

# --- workflows ------------------------------------------------------------------
# Los workflows corren sobre main: es la única rama donde se encadenan solos (workflow_run).
WORKFLOW_REF="main"

# active_run <archivo.yml> -> deja en RUN_ID una corrida en cola o en curso; 1 si no hay.
RUN_ID=""
active_run() {
  RUN_ID=""
  spin "Buscando corridas de $1 en curso" gh run list -R "$REPO" -w "$1" -L 10 --json databaseId,status \
    --jq '.[] | select(.status != "completed") | .databaseId' || { stop_if_offline; show_log; die "No se pudieron leer las corridas de $1."; }
  RUN_ID="$(tail -n 1 "$LOG")"
  [ -n "$RUN_ID" ]
}

# wait_run <archivo.yml> <id> -> espera a que termine; 1 si no terminó bien.
wait_run() {
  info "Corrida: https://github.com/$REPO/actions/runs/$2"
  if spin "Esperando a que termine $1" gh run watch "$2" -R "$REPO" --exit-status --interval 15; then
    ok "$1: terminó bien"
    return 0
  fi
  err "$1: terminó con error. Detalle: https://github.com/$REPO/actions/runs/$2"
  return 1
}

# dispatch_run <archivo.yml> -> lo lanza a mano sobre main y deja su id en RUN_ID. gh no devuelve el id: se busca la
# corrida workflow_dispatch creada después del lanzamiento.
dispatch_run() {
  local since n=0
  since="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  task "Lanzando $1" "$1: lanzado sobre $WORKFLOW_REF" gh workflow run "$1" -R "$REPO" --ref "$WORKFLOW_REF" \
    || die "GitHub no aceptó lanzar $1."
  RUN_ID=""
  while [ -z "$RUN_ID" ] && [ "$n" -lt 20 ]; do
    sleep 3; n=$((n + 1))
    RUN_ID="$(gh run list -R "$REPO" -w "$1" -e workflow_dispatch -L 5 --json databaseId,createdAt \
      --jq ".[] | select(.createdAt >= \"$since\") | .databaseId" 2>/dev/null | tail -n 1)"
  done
  [ -n "$RUN_ID" ] || die "Se lanzó $1, pero no aparece la corrida. Revisa https://github.com/$REPO/actions"
}

# last_commit <rutas…> -> el último commit de main que tocó esas rutas (sin contar los .md). Deja el sha en OUT_SHA.
OUT_SHA=""
last_commit() {
  spin "Trayendo main de GitHub" git -C "$ROOT" fetch --quiet origin "$WORKFLOW_REF" \
    || { show_log; die "No se pudo traer main de GitHub."; }
  OUT_SHA="$(git -C "$ROOT" log -1 --format=%H "origin/$WORKFLOW_REF" -- "$@" ':(exclude)*.md')"
  [ -n "$OUT_SHA" ] || die "No se encontró ningún commit de main que toque $*."
}

# chained_run <archivo.yml> -> espera hasta un minuto a que GitHub cree la corrida encadenada (workflow_run) a la que
# acaba de terminar, y deja su id en RUN_ID. 1 si no aparece.
chained_run() {
  local n=0
  while [ "$n" -lt 6 ]; do
    active_run "$1" && return 0
    sleep 10; n=$((n + 1))
  done
  return 1
}
