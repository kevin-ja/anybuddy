# Paso: Deploy de la api y el bot
#
# Por SSM, desde adentro del EC2: los tres contenedores Up, /health de la api en 200 y el bot conectado a Discord.
# Si falta algo, espera el deploy-app que encadenó el paso 06 o lo lanza a mano. La primera vez la api baja los
# modelos del Release: puede tardar varios minutos en responder.
. "$(dirname "${BASH_SOURCE[0]}")/../common/step.sh"

CONTAINERS="anybuddy-vector-db anybuddy-api anybuddy-bot"

# Una línea "CLAVE valor" por dato; ssm_value las lee.
STATUS_SCRIPT='
for c in '"$CONTAINERS"'; do echo "STATE_$c $(docker inspect -f "{{.State.Status}}" "$c" 2>/dev/null || echo falta)"; done
echo "HEALTH $(curl -s -o /dev/null -w "%{http_code}" --max-time 10 http://127.0.0.1:8080/health)"
if docker logs anybuddy-bot 2>&1 | grep -q "Bot conectado exitosamente"; then echo "BOT ok"; else echo "BOT no"; fi
'

read_status() {
  local c state
  spin "Revisando los contenedores en el EC2" ssm_run "$STATUS_SCRIPT" || { cat "$WORK/ssm.out" >&2; todo "No se pudo revisar el EC2 por SSM"; return; }
  for c in $CONTAINERS; do
    state="$(ssm_value "STATE_$c")"
    if [ "$state" = "running" ]; then ok "$c: Up"; else todo "$c: $state"; fi
  done
  if [ "$(ssm_value HEALTH)" = "200" ]; then ok "api: /health responde 200"; else todo "api: /health responde '$(ssm_value HEALTH)'"; fi
  if [ "$(ssm_value BOT)" = "ok" ]; then ok "bot: conectado a Discord"
  else todo "bot: no se conectó a Discord (revisa DISCORD_BOT_TOKEN y el intent message_content)"; fi
}

review() {
  check_aws
  check_github
  check_box || return
  if active_run deploy-app.yml; then todo "Deploy: deploy-app está corriendo"; return; fi
  read_status
}

# Después del deploy la api tarda en arrancar: se reintenta hasta 10 minutos antes de darlo por fallido.
verify() {
  local n=0
  check_box || return
  while :; do
    TODO=()
    read_status
    [ ${#TODO[@]} -eq 0 ] && return
    [ "$n" -ge 20 ] && return
    info "Todavía no está listo: se vuelve a revisar en 30 s ($((n + 1))/20)."
    sleep 30; n=$((n + 1))
  done
}

apply() {
  [ -n "$INSTANCE_ID" ] || die "No hay EC2 al que desplegar: falta el paso 04."
  if ! active_run deploy-app.yml && ! chained_run deploy-app.yml; then dispatch_run deploy-app.yml; fi
  wait_run deploy-app.yml "$RUN_ID" || die "El deploy no terminó bien."
}

run_step
