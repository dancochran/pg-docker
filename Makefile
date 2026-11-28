.PHONY: help init lint build scan sbom up down restart status logs psql conn backup restore test

COMPOSE := docker compose -f compose.yaml

help: ## Show available targets
	@grep -E '^[a-zA-Z0-9_-]+:.*?## ' $(MAKEFILE_LIST) | awk 'BEGIN {FS = ":.*?## "}; {printf "  \033[36m%-12s\033[0m %s\n", $$1, $$2}'

init: ## Generate complex admin password secret and bootstrap .env
	./scripts/init-secrets.sh

lint: ## Run Dockerfile, Compose, and shell script static checks
	hadolint Dockerfile
	$(COMPOSE) config --quiet
	sh -n scripts/healthcheck.sh
	bash -n scripts/*.sh
	shellcheck scripts/*.sh

build: ## Build the PostgreSQL 18 container image (uses BuildKit/buildx)
	$(COMPOSE) build

scan: ## Scan the built image for HIGH/CRITICAL CVEs with Trivy
	trivy image --severity HIGH,CRITICAL pg-docker:18.7

sbom: ## Generate a package summary SBOM with Syft
	syft pg-docker:18.7

up: init ## Initialize secrets (if needed) and start PostgreSQL in background
	$(COMPOSE) up -d

down: ## Stop and remove containers (preserves persistent volume)
	$(COMPOSE) down

restart: ## Restart the PostgreSQL service
	$(COMPOSE) restart

status: ## Show container status and health
	$(COMPOSE) ps

logs: ## Follow container logs
	$(COMPOSE) logs -f --tail=100

psql: ## Open an interactive psql session inside the container
	./scripts/psql.sh

conn: ## Display redacted local connection details and usage hints
	./scripts/connection-info.sh

backup: ## Run an atomic, checksummed full-cluster backup
	./scripts/backup.sh

restore: ## Restore from a backup archive (usage: make restore FILE=backups/pg-backup-....tar.gz)
	@if [ -z "$(FILE)" ]; then echo "Usage: make restore FILE=backups/pg-backup-<timestamp>.tar.gz"; exit 1; fi
	./scripts/restore.sh "$(FILE)"

test: ## Run isolated end-to-end smoke & backup/restore round-trip tests
	./scripts/smoke-test.sh
