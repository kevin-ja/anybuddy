# SSM: correr un comando dentro del EC2 y leer su salida, sin SSH ni puertos abiertos. Se carga con `.`;
# compatible con bash 3.2. La api solo escucha en 127.0.0.1 del EC2: revisarla y probarla es desde adentro.

INSTANCE_ID=""

# find_instance -> deja en INSTANCE_ID el EC2 del servicio que está prendido; 1 si no hay.
find_instance() {
  spin "Buscando el EC2 del servicio" aws ec2 describe-instances \
    --filters "Name=tag:Role,Values=$PROJECT-app" "Name=instance-state-name,Values=running" \
    --query 'Reservations[].Instances[].InstanceId' --output text || { show_log; die "No se pudo consultar EC2."; }
  INSTANCE_ID="$(tail -n 1 "$LOG" | awk '{print $1}')"
  case "$INSTANCE_ID" in i-*) return 0 ;; *) INSTANCE_ID=""; return 1 ;; esac
}

# El agente de SSM tarda 1–2 minutos en registrarse después de que arranca el EC2.
ssm_online() {
  [ "$(aws ssm describe-instance-information --filters "Key=InstanceIds,Values=$INSTANCE_ID" \
    --query 'InstanceInformationList[0].PingStatus' --output text 2>/dev/null)" = "Online" ]
}

# ssm_run "<script de shell>" -> lo corre como root en el EC2. La salida queda en $WORK/ssm.out; 1 si falló.
SSM_TIMEOUT=300
ssm_run() {
  local id status n=0
  jq -n --arg i "$INSTANCE_ID" --arg c "$1" \
    '{InstanceIds: [$i], DocumentName: "AWS-RunShellScript", Parameters: {commands: [$c]}}' > "$WORK/ssm.json" || return 1
  id="$(aws ssm send-command --cli-input-json "file://$WORK/ssm.json" --query Command.CommandId --output text)" || return 1
  while [ "$n" -lt "$SSM_TIMEOUT" ]; do
    sleep 2; n=$((n + 2))
    status="$(aws ssm get-command-invocation --command-id "$id" --instance-id "$INSTANCE_ID" \
      --query Status --output text 2>/dev/null)" || continue   # recién enviado, todavía no existe
    case "$status" in Pending|InProgress|Delayed) continue ;; esac
    aws ssm get-command-invocation --command-id "$id" --instance-id "$INSTANCE_ID" \
      --query StandardOutputContent --output text > "$WORK/ssm.out"
    [ "$status" = "Success" ]
    return
  done
  echo "El comando no terminó en ${SSM_TIMEOUT}s." > "$WORK/ssm.out"
  return 1
}

# ssm_value <clave> -> el valor de una línea "CLAVE valor" de la salida.
ssm_value() { awk -v k="$1" '$1 == k { $1 = ""; sub(/^ /, ""); print; exit }' "$WORK/ssm.out"; }

wait_online() {
  local n=0
  while [ "$n" -lt 30 ]; do ssm_online && return 0; sleep 10; n=$((n + 1)); done
  return 1
}

# check_box -> el EC2 existe y responde por SSM. Con check no espera: si recién arranca, lo marca como pendiente.
check_box() {
  local how=ssm_online
  if [ "$SETUP_MODE" != "check" ]; then how=wait_online; fi
  if ! find_instance; then todo "EC2: no hay uno prendido (paso 04)"; return 1; fi
  if ! spin "Esperando a que el EC2 responda por SSM" "$how"; then
    todo "EC2 $INSTANCE_ID: todavía no responde por SSM (recién creado: espera un par de minutos)"; return 1
  fi
  ok "EC2 $INSTANCE_ID: responde por SSM"
}
