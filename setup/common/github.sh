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
