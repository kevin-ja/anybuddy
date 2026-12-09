# Setup de los dos sistemas de anybuddy (setup.plan.md). Se corre desde la raíz del repo.
# Los datos salen de .env (plantilla: .env.example) y .env.prod (plantilla: .env.prod.example). La lógica vive en setup/.

SHELL := /bin/bash
.DEFAULT_GOAL := help

.PHONY: help ingest-create ingest-check ingest-test ingest-run ingest-local serve-create serve-check serve-test serve-status

help: ## Muestra esta ayuda
	@grep -E '^[a-z-]+:.*## ' $(MAKEFILE_LIST) | sed -E 's/:.*## /\t/' | column -t -s "$$(printf '\t')"

ingest-create: ## Ingesta: crea lo que falte (base, bucket, ECR, rol, GitHub, imagen y primera ingesta)
	@bash setup/run.sh create ingest

ingest-check: ## Ingesta: qué está listo y qué falta. Solo lee
	@bash setup/run.sh check ingest

ingest-test: ## Ingesta: la corre en local y prueba la base; con .env, revisa también la de S3. Necesita Docker
	@bash setup/run.sh test ingest

ingest-run: ## Ingesta: lanza ingest.yml en GitHub y espera a que termine
	@bash setup/run.sh run ingest

ingest-local: ## Ingesta: la corre en tu máquina, sin AWS (pipelines/ingestion/run_local.sh)
	@bash pipelines/ingestion/run_local.sh

serve-create: ## Servicio: crea lo que falte (base, red, EC2, ECR, rol, GitHub, imágenes, deploy y base). El EC2 cobra
	@bash setup/run.sh create serve

serve-check: ## Servicio: qué está listo y qué falta. Solo lee
	@bash setup/run.sh check serve

serve-test: ## Servicio: /health y tres preguntas a /chat desde adentro del EC2, por SSM
	@bash setup/run.sh test serve

serve-status: ## Servicio: contenedores y memoria del EC2, por SSM. Solo lee
	@bash setup/run.sh status serve
