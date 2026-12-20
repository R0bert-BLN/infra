ENV_FILE ?= .env
COMPOSE := docker compose --env-file $(ENV_FILE)
TOFU := HOST_UID=$$(id -u) HOST_GID=$$(id -g) $(COMPOSE) run --rm tofu
EDGE_SUBNET := 10.123.0.0/24

export PROJECT_DIR := $(abspath $(or $(project),.))
export PROJECT_NAME := $(notdir $(PROJECT_DIR))

.PHONY: help networks up down restart ps logs config setup tofu check bootstrap require-project state-db provision

help: ## Show available targets
	@grep -E '^[a-z-]+:.*## ' $(MAKEFILE_LIST) | awk 'BEGIN {FS = ":.*## "}; {printf "  %-10s %s\n", $$1, $$2}'

networks: ## Create the shared networks
	@docker network inspect edge >/dev/null 2>&1 || docker network create --subnet $(EDGE_SUBNET) edge
	@docker network inspect data >/dev/null 2>&1 || docker network create data

setup: networks ## Run the jobs that must finish before the services start
	$(COMPOSE) run --rm -T keycloak-db-init

bootstrap: networks ## Run the jobs that need the services up (after make up)
	$(COMPOSE) run --rm -T keycloak-bootstrap

up: networks setup ## Start all services
	$(COMPOSE) up -d --build --wait
	$(MAKE) bootstrap

down: ## Stop all services
	$(COMPOSE) --profile "*" down

restart: ## Restart all services
	$(MAKE) down
	$(MAKE) up

ps: ## Show service status
	$(COMPOSE) ps

logs: ## Follow logs (one service with s=<name>)
	$(COMPOSE) logs -f $(s)

config: ## Show the effective configuration
	$(COMPOSE) config

tofu: require-project networks ## Run OpenTofu in a project (project=../name args="...")
	@mkdir -p tofu/.plugin-cache
	@$(TOFU) $(args)

check: networks ## Run the checks
	@mkdir -p tofu/.plugin-cache
	$(COMPOSE) --profile "*" config -q
	$(TOFU) fmt -check -recursive

require-project:
	@test -n "$(project)" || { echo "missing project=../<name>" >&2; exit 1; }
	@test -d "$(PROJECT_DIR)/tofu" || { echo "$(PROJECT_DIR)/tofu does not exist" >&2; exit 1; }

state-db: ## Create the database that holds the OpenTofu states
	@$(COMPOSE) exec -T postgres sh -c 'psql -q -v ON_ERROR_STOP=1 -U "$$POSTGRES_USER" -d postgres' < postgres/init-state-db.sql

provision: require-project networks state-db ## Create or update a project's resources
	@mkdir -p tofu/.plugin-cache
	$(TOFU) init -input=false
	$(TOFU) apply
