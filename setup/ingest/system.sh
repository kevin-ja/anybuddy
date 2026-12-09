# Ingesta: lo lee setup/run.sh.
# shellcheck disable=SC2034
NAME="Ingesta"
STACK="ingest"
ROLE_VAR="AWS_ROLE_ARN_INGEST"
MODES="test run destroy"
REQUIRED=(AWS_SSO_START_URL AWS_SSO_REGION AWS_ACCOUNT_ID AWS_ROLE_NAME AWS_PROFILE AWS_REGION GITHUB_REPO)
STEPS="shared/01_tools shared/02_sessions shared/03_base shared/04_infra shared/05_github ingest/06_image ingest/07_run"
COST="💰 Casi nada: un bucket de S3 y un repo de ECR (centavos al mes). El runner de GitHub es gratis en un repo público."
NEXT="Sigue: make ingest-test (prueba la ingesta) y make serve-create (el bot que la usa)."
DESTROY_NOTE="Se destruye la ingesta: el bucket anybuddy-artifacts-<cuenta> con la base vectorial (se regenera con
make ingest-create), el repo de ECR anybuddy-ingestion, el rol anybuddy-gha-ingest y la variable AWS_ROLE_ARN_INGEST.
No se toca: la base compartida, TFSTATE_BUCKET, ENV_PROD ni nada del servicio. El servicio sigue andando con la base
que ya tiene el EC2, pero no recibe una nueva hasta volver a crear la ingesta."
