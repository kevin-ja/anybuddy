# Paso: Prueba del servicio
#
# Todo por SSM, desde adentro del EC2 (la api solo escucha en 127.0.0.1): /health en 200 y tres preguntas a /chat, una
# por herramienta del agente. Cada respuesta tiene que llegar, no venir degradada, haber usado su herramienta y traer
# el dato esperado. La del
# reglamento comprueba de paso que Chroma tiene la base y que los modelos cargaron. No prueba Discord: el paso 07 ya
# revisa que el bot se conectó.
. "$(dirname "${BASH_SOURCE[0]}")/../common/step.sh"

# Pregunta|herramienta que la responde|lo que tiene que decir la respuesta (regex, sin distinguir mayúsculas)
QUESTIONS="What is the link for the practical classes?|get_class_link|practice-classes
When is the deadline for Sprint 2?|get_sprint_deadline|june 26|26 de junio
How long does each Sprint last?|search_academy_faqs|three|3|tres"

ask() {
  local body
  body="$(jq -nc --arg m "$1" '{message: $m, user_id: "setup-serve-test"}' | base64 | tr -d '\n')"
  ssm_run "printf '%s' '$body' | base64 -d | curl -s --max-time 120 -H 'Content-Type: application/json' -d @- http://127.0.0.1:8080/chat"
}

body() {
  local line question tool pattern response degraded total
  [ "$HAVE_ENV" = "1" ] || die "serve-test necesita .env: prueba el EC2 de tu cuenta."
  check_aws
  if ! find_instance; then todo "EC2: no hay uno prendido (make serve-create)"; return; fi
  # shellcheck disable=SC2034  # lo lee ssm_run
  SSM_TIMEOUT=180   # lo lee ssm_run: una respuesta de /chat puede tardar
  spin "GET /health" ssm_run 'curl -s -o /dev/null -w "HEALTH %{http_code}\n" --max-time 10 http://127.0.0.1:8080/health' \
    || { cat "$WORK/ssm.out" >&2; todo "No se pudo correr el comando por SSM"; return; }
  if [ "$(ssm_value HEALTH)" = "200" ]; then ok "GET /health: 200"; else todo "GET /health: $(ssm_value HEALTH)"; return; fi

  while IFS= read -r line; do
    question="${line%%|*}"; line="${line#*|}"
    tool="${line%%|*}"; pattern="${line#*|}"
    if ! spin "POST /chat: $question" ask "$question" || ! jq -e . "$WORK/ssm.out" >/dev/null 2>&1; then
      todo "$tool: la api no respondió JSON"; sed 's/^/    /' "$WORK/ssm.out" | head -n 5 >&2; continue
    fi
    response="$(jq -r '.response // ""' "$WORK/ssm.out")"
    degraded="$(jq -r '.degraded' "$WORK/ssm.out")"
    total="$(jq -r '.timings_ms.total // empty' "$WORK/ssm.out")"
    if [ -z "$response" ]; then todo "$tool: respuesta vacía"
    elif [ "$degraded" != "false" ]; then todo "$tool: degraded=$degraded (la base vectorial no respondió)"
    elif ! jq -e --arg t "$tool" '.timings_ms.tools_detail | has($t)' "$WORK/ssm.out" >/dev/null 2>&1; then
      todo "$tool: el agente respondió sin usar esa herramienta"
    elif ! printf '%s' "$response" | grep -qiE "$pattern"; then todo "$tool: la respuesta no dice '$pattern'"
    else ok "$tool: \"$question\"${total:+ ($total ms)}"; fi
    printf '      → %s\n' "$(printf '%s' "$response" | tr '\n' ' ' | cut -c1-140)"
    printf '      timings_ms: %s\n' "$(jq -c '.timings_ms' "$WORK/ssm.out")"
  done <<EOF2
$QUESTIONS
EOF2
}

run_task
