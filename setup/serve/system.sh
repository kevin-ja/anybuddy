# Servicio: lo lee setup/run.sh.
# shellcheck disable=SC2034
NAME="Servicio"
STACK="serve"
ROLE_VAR="AWS_ROLE_ARN_SERVE"
MODES="test status destroy"
REQUIRED=(AWS_SSO_START_URL AWS_SSO_REGION AWS_ACCOUNT_ID AWS_ROLE_NAME AWS_PROFILE AWS_REGION GITHUB_REPO)
STEPS="shared/01_tools shared/02_sessions shared/03_base shared/04_infra shared/05_github serve/06_images
       serve/07_deploy serve/08_vector_db"
COST="💰 Desde el paso 04 cobra: el EC2 t3.medium (~USD 30–35 al mes mientras esté prendido)."
NEXT="Sigue: make serve-test (prueba la api desde adentro del EC2) y escríbele al bot en Discord."
DESTROY_NOTE="Se destruye el servicio: el EC2 (deja de cobrar y el bot deja de responder), la red, los repos de
ECR anybuddy-api y anybuddy-bot, el bucket de Ansible, los roles y la variable AWS_ROLE_ARN_SERVE.
No se toca: la base compartida, TFSTATE_BUCKET, ENV_PROD ni nada de la ingesta."
