# Servicio: lo lee setup/run.sh.
# shellcheck disable=SC2034
NAME="Servicio"
STACK="serve"
ROLE_VAR="AWS_ROLE_ARN_SERVE"
REQUIRED=(AWS_SSO_START_URL AWS_SSO_REGION AWS_ACCOUNT_ID AWS_ROLE_NAME AWS_PROFILE AWS_REGION GITHUB_REPO)
STEPS="shared/01_tools shared/02_sessions shared/03_base shared/04_infra shared/05_github"
COST="💰 Desde el paso 04 cobra: el EC2 t3.medium (~USD 30–35 al mes mientras esté prendido)."
NEXT="Sigue: los pasos de las imágenes, el deploy y la base vectorial (fase 3 del plan)."
