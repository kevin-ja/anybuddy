# Setup de los dos sistemas de anybuddy (setup.plan.md). Se corre desde la raíz del repo.
# Los datos salen de .env (plantilla: .env.example) y .env.prod (plantilla: .env.prod.example). La lógica vive en setup/.

SHELL := /bin/bash
.DEFAULT_GOAL := help

.PHONY: help ingest-create ingest-check serve-create serve-check

help: ## Muestra esta ayuda
	@grep -E '^[a-z-]+:.*## ' $(MAKEFILE_LIST) | sed -E 's/:.*## /\t/' | column -t -s "$$(printf '\t')"

ingest-create: ## Ingesta: crea lo que falte (base, bucket, ECR, rol y variables de GitHub)
	@bash setup/run.sh create ingest

ingest-check: ## Ingesta: qué está listo y qué falta. Solo lee
	@bash setup/run.sh check ingest

serve-create: ## Servicio: crea lo que falte (base, red, EC2, ECR, rol y variables de GitHub). El EC2 cobra
	@bash setup/run.sh create serve

serve-check: ## Servicio: qué está listo y qué falta. Solo lee
	@bash setup/run.sh check serve
