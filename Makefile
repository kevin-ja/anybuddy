# Setup de los dos sistemas de anybuddy (ingesta y servicio). Se corre desde la raíz del repo.
# Los datos salen de .env (plantilla: .env.example): configuración y secretos. La lógica vive en setup/.

SHELL := /bin/bash
.DEFAULT_GOAL := help

.PHONY: help ingest-create ingest-check ingest-test ingest-run serve-create serve-check serve-test serve-status ingest-destroy serve-destroy

help: ## Muestra esta ayuda
	@grep -E '^[a-z-]+:.*## ' $(MAKEFILE_LIST) | sed -E 's/:.*## /\t/' | column -t -s "$$(printf '\t')"

ingest-create: ## Ingesta: crea lo que falte (base, bucket, ECR, rol y GitHub). No corre la ingesta
	@bash setup/run.sh create ingest

ingest-check: ## Ingesta: qué está listo y qué falta. Solo lee
	@bash setup/run.sh check ingest

ingest-test: ## Ingesta: la última corrida, y que la base de S3 esté al día y se abra
	@bash setup/run.sh test ingest

ingest-run: ## Ingesta: construye la imagen si hace falta, corre la ingesta en GitHub y espera
	@bash setup/run.sh run ingest

serve-create: ## Servicio: crea lo que falte (base, red, EC2, ECR, rol, GitHub, imágenes, deploy y base). El EC2 cobra
	@bash setup/run.sh create serve

serve-check: ## Servicio: qué está listo y qué falta. Solo lee
	@bash setup/run.sh check serve

serve-test: ## Servicio: /health y tres preguntas a /chat desde adentro del EC2, por SSM
	@bash setup/run.sh test serve

serve-status: ## Servicio: contenedores y memoria del EC2, por SSM. Solo lee
	@bash setup/run.sh status serve

ingest-destroy: ## Ingesta: destruye su bucket, su ECR y su rol. Nunca la base compartida ni el servicio
	@bash setup/run.sh destroy ingest

serve-destroy: ## Servicio: destruye el EC2 (deja de cobrar), la red, sus ECR y sus roles. Nunca la base ni la ingesta
	@bash setup/run.sh destroy serve
