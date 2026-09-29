# Pipecast — developer commands (keep in sync with CLAUDE.md "Commands").
SHELL := /bin/bash
.DEFAULT_GOAL := help

COMPOSE := docker compose -f infra/docker-compose.yml
UV := cd backend && uv run
PNPM := cd web && pnpm
DAYS ?= 7

.PHONY: help install up down logs migrate seed advance test test-backend test-web e2e \
        check lint typecheck fmt api-client

help: ## List commands
	@grep -E '^[a-zA-Z_-]+:.*?## ' $(MAKEFILE_LIST) | awk -F':.*?## ' '{printf "  %-14s %s\n", $$1, $$2}'

install: ## Install backend (uv) and web (pnpm) dependencies on the host
	cd backend && uv sync
	cd web && pnpm install --frozen-lockfile

up: ## Start the full local stack (postgres, redis, minio, api, worker, beat, web)
	$(COMPOSE) up -d --build --wait
	@echo "Web: http://localhost:3000  API: http://localhost:8000/api/docs  MinIO: http://localhost:9001"

down: ## Stop the local stack
	$(COMPOSE) down

logs: ## Tail logs of all services
	$(COMPOSE) logs -f --tail=100

migrate: ## Run Alembic migrations (as the owner role)
	@echo "migrate: Alembic is wired up in P0.2"

seed: ## Generate synthetic data for a demo org and import it
	cd synthetic && uv run --python 3.12 python -m synthetic generate --org demo --seed 42 --out ../data/demo/

advance: ## Move the synthetic world forward DAYS days (default 7)
	cd synthetic && uv run --python 3.12 python -m synthetic advance --state ../data/demo/ --days $(DAYS)

test: test-backend test-web ## Backend + frontend unit tests

test-backend:
	$(UV) pytest

test-web:
	$(PNPM) test

e2e: ## Playwright end-to-end tests
	@echo "e2e: Playwright suite is added with the first UI flows (P0.6)"

lint: ## Lint + format checks
	$(UV) ruff check .
	$(UV) ruff format --check .
	$(PNPM) lint
	$(PNPM) format:check

typecheck: ## mypy --strict on backend/app + tsc
	$(UV) mypy
	$(PNPM) typecheck

check: lint typecheck test ## Lint + typecheck + tests (must pass before a task is done)

fmt: ## Auto-format backend and web
	$(UV) ruff check --fix .
	$(UV) ruff format .
	$(PNPM) format

api-client: ## Regenerate the TypeScript API client from OpenAPI
	@echo "api-client: generator is wired up in P0.7"
