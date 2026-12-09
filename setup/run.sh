#!/usr/bin/env bash
# Crea, revisa, prueba u opera un sistema de anybuddy. Lo llama el Makefile:
#
#   bash setup/run.sh create ingest|serve   crea lo que falte, en orden
#   bash setup/run.sh check  ingest|serve   solo lee: qué está listo y qué falta
#   bash setup/run.sh test   ingest         prueba el sistema de punta a punta (sin .env, solo la parte local)
#   bash setup/run.sh run    ingest         lanza la ingesta en GitHub y espera a que termine
#   bash setup/run.sh status serve          contenedores y memoria del EC2, por SSM
#
# Los datos salen de .env (configuración, ver .env.example) y .env.prod (secretos, ver .env.prod.example).
# Compatible con bash 3.2, el que trae macOS (por eso sin `set -u`).
set -o pipefail

export ROOT SETUP_MODE SETUP_LOG CREATE_COMMAND STACK ROLE_VAR HAVE_ENV
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)" || exit 1
SETUP_MODE="$1"; SETUP_LOG=""
SYSTEM="$2"
# shellcheck source=/dev/null
. "$ROOT/setup/common/ui.sh"
# shellcheck source=/dev/null
. "$ROOT/setup/common/env.sh"

usage() { awk 'NR > 1 && /^#/ { sub(/^# ?/, ""); print; next } NR > 1 { exit }' "$0"; }

step_title() { sed -n 's/^# Paso: //p' "$1" | head -n 1; }

# --- inicio ---------------------------------------------------------------------
case "$SETUP_MODE" in create|check|test|run|status) ;; *) usage; exit 2 ;; esac
case "$SYSTEM" in ingest|serve) ;; *) usage; exit 2 ;; esac
[ $# -eq 2 ] || { usage; exit 2; }

# Define NAME, STACK, ROLE_VAR, REQUIRED, STEPS, COST y NEXT (y MODES, lo que admite además de create y check).
# shellcheck source=/dev/null
. "$ROOT/setup/$SYSTEM/system.sh" || exit 1
COMMAND="make $SYSTEM-$SETUP_MODE"
CREATE_COMMAND="make $SYSTEM-create"
case " create check $MODES " in *" $SETUP_MODE "*) ;; *) die "$NAME no tiene $SETUP_MODE todavía." ;; esac

if [ "$(id -u)" -eq 0 ]; then die "Córrelo sin sudo: tus sesiones de AWS y GitHub están en tu usuario."; fi
# create y run pueden preguntar algo; check, test y status solo leen o prueban (corren también en CI).
case "$SETUP_MODE" in
  create|run) [ -t 0 ] || die "Córrelo en una terminal interactiva: puede necesitar preguntarte algo." ;;
esac

# --- .env y .env.prod: lo primero, antes de tocar nada -------------------------
need_file() {
  [ -f "$ROOT/$1" ] && return 0
  err "No existe $1"
  echo "  Créalo, complétalo y vuelve a correr $COMMAND:" >&2
  echo "    cp $1.example $1" >&2
  exit 1
}

# test corre sin .env (en CI no hay AWS): solo la parte local.
HAVE_ENV=1
if [ "$SETUP_MODE" = "test" ] && [ ! -f "$ROOT/.env" ]; then
  HAVE_ENV=0
  warn "Sin .env: se prueba solo la parte local."
else
  need_file .env
  if ! env_load "$ROOT/.env" "${REQUIRED[@]}"; then
    err ".env incompleto o con errores (${#ENV_PROBLEMS[@]}):"
    for problem in "${ENV_PROBLEMS[@]}"; do echo "      $problem" >&2; done
    echo "  Corrígelo y vuelve a correr: $COMMAND" >&2
    exit 1
  fi
fi
# Con check, .env.prod lo revisa el paso 05: que falte no impide ver el resto.
if [ "$SETUP_MODE" = "create" ]; then
  need_file .env.prod
  if ! env_prod_load "$ROOT/.env.prod"; then
    err ".env.prod incompleto o con errores (${#ENV_PROBLEMS[@]}):"
    for problem in "${ENV_PROBLEMS[@]}"; do echo "      $problem" >&2; done
    echo "  Corrígelo y vuelve a correr: $COMMAND" >&2
    exit 1
  fi
  # shellcheck disable=SC2086  # una lista de nombres, separados a propósito
  unset $ENV_PROD_KEYS   # los secretos los vuelve a leer solo el paso 05
fi

case "$SETUP_MODE" in test|run|status) STEPS="$SYSTEM/$SETUP_MODE" ;; esac
STEPS_FOUND=()
for step in $STEPS; do
  [ -f "$ROOT/setup/$step.sh" ] || die "Falta setup/$step.sh."
  STEPS_FOUND+=("$ROOT/setup/$step.sh")
done

mkdir -p "$ROOT/setup/logs" || die "No se pudo crear setup/logs."
SETUP_LOG="$ROOT/setup/logs/$SYSTEM-$SETUP_MODE-$(date +%Y%m%d-%H%M%S).log"
( umask 077 && : > "$SETUP_LOG" ) || die "No se pudo crear el registro."

# --- informe --------------------------------------------------------------------
if [ "$HAVE_ENV" -eq 1 ]; then title "$NAME · AWS $AWS_ACCOUNT_ID · repo $GITHUB_REPO"; else title "$NAME · sin AWS"; fi
if [ "$SETUP_MODE" = "create" ]; then
  echo "  Se harán estos pasos, en orden. Lo que ya esté listo no se repite:"
  i=0
  for file in "${STEPS_FOUND[@]}"; do i=$((i + 1)); printf '    %2d. %s\n' "$i" "$(step_title "$file")"; done
  echo
  printf '%s\n' "$COST" | sed 's/^/  /'
  echo
  confirm "¿Empezar?" || { echo "No se cambió nada."; exit 1; }
fi

# --- pasos ----------------------------------------------------------------------
trap 'exit 130' INT TERM
total=${#STEPS_FOUND[@]}; i=0; pending=0
for file in "${STEPS_FOUND[@]}"; do
  i=$((i + 1))
  title "$(printf '[%2d/%d] %s' "$i" "$total" "$(step_title "$file")")"
  # Cada paso corre aparte: lo que cambie en su entorno no afecta a los demás.
  SETUP_COMMAND="$COMMAND" bash "$file"
  rc=$?
  if [ "$rc" -eq 130 ]; then echo; echo "Cancelado. Para continuar: $COMMAND"; exit 130; fi
  if [ "$rc" -eq 0 ]; then continue; fi
  if [ "$SETUP_MODE" = "check" ]; then pending=$((pending + 1)); continue; fi
  echo >&2
  err "Se detuvo en el paso $i de $total. Lo anterior quedó hecho."
  echo "    Detalle:        ${SETUP_LOG#"$ROOT"/}" >&2
  echo "    Para continuar: $COMMAND" >&2
  exit 1
done

if [ "$SETUP_MODE" = "check" ]; then
  if [ "$pending" -eq 0 ]; then title "$NAME: todo listo."; exit 0; fi
  title "$NAME: $pending de $total pasos con algo pendiente. Para completarlo: $CREATE_COMMAND"
  exit 1
fi
title "$NAME: listo."
if [ "$SETUP_MODE" = "create" ]; then printf '%s\n' "$NEXT" | sed 's/^/  /'; fi
exit 0
