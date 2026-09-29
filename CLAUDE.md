# CLAUDE.md — Pipecast

> Working product name: **Pipecast**. Rename freely; nothing depends on it.

## What we are building
A multi-tenant SaaS **revenue forecasting engine** for B2B sales teams. It ingests CRM pipeline data
(current opportunities + full change history + won/lost history + invoices/payments), and produces
**worst / expected / best-case forecasts of booked and collected revenue for the next 30/60/90 days**
and for fiscal periods. Its defining feature: **it explains exactly why the forecast changed between
two runs**, attributing the change to specific deals, stage moves, close-date slips, amount changes,
aging/inactivity, and model recalibration.

Primary market: Indian B2B companies first (₹, lakh/crore formatting, April–March fiscal year,
Diwali seasonality, Government/PSU payment delays), but everything is configurable per organization.

## Read these before any work
1. `docs/SPEC.md` — the full product and technical specification. **Source of truth.**
2. `docs/ROADMAP.md` — phases, tasks, acceptance criteria. Work strictly in phase order.
3. `docs/PROGRESS.md` — current status. **You must update it after every completed task** (see below).

If the spec is ambiguous, choose the simplest option consistent with it, implement it, and record the
decision in `docs/DECISIONS.md` (create it if missing: date, decision, reason, alternatives).
Do not silently deviate from the spec. If a spec decision is clearly wrong, write it in DECISIONS.md
and flag it in PROGRESS.md under "Needs human review" before proceeding.

## Stack (do not substitute without a DECISIONS.md entry)
- **Backend:** Python 3.12, FastAPI, SQLAlchemy 2.0 (typed ORM), Alembic, Pydantic v2, uv for deps
- **Jobs:** Celery 5 + Redis 7 (forecast runs, imports, CRM syncs, training, scheduled jobs via Celery beat)
- **DB:** PostgreSQL 16 with Row-Level Security for tenant isolation
- **Object storage:** S3-compatible (MinIO locally) for model artifacts and uploaded files
- **ML/stats:** numpy, pandas, scikit-learn, LightGBM, lifelines, scipy, shap
- **Frontend:** Next.js 15 (App Router) + TypeScript (strict), Tailwind CSS, shadcn/ui, TanStack Query,
  TanStack Table, Apache ECharts (echarts-for-react), Zod, react-hook-form, pnpm
- **API client:** generated from FastAPI's OpenAPI schema with `openapi-typescript` + `openapi-fetch`
- **Testing:** pytest (+ pytest-asyncio, hypothesis for numeric invariants), Vitest, Playwright
- **Quality:** ruff (lint+format), mypy --strict on `backend/app`, eslint, prettier
- **Local dev:** Docker Compose (postgres, redis, minio, api, worker, beat, web)

## Repository layout
```
/backend
  /app
    /api            # FastAPI routers (thin: validation + auth + call services)
    /core           # config, security, db session, tenancy, logging
    /models         # SQLAlchemy ORM models
    /schemas        # Pydantic request/response models
    /services       # business logic (imports, snapshots, runs, explanations)
    /engine         # forecasting engine — PURE functions, no DB access
      /features     # point-in-time feature builders
      /win          # win-probability model
      /timing       # time-to-close, slippage, seasonality
      /reps         # salesperson calibration
      /cash         # payment delay / collections
      /simulate     # Monte Carlo scenario engine
      /explain      # forecast change attribution + narrative
      /accuracy     # backtest + accuracy metrics
    /integrations   # hubspot, zoho, salesforce, csv adapters -> canonical schema
    /workers        # celery tasks (orchestrate services)
  /alembic
  /tests
/synthetic          # synthetic data generator (standalone package, also used by tests & demo)
/web                # Next.js app
/docs               # SPEC, ROADMAP, PROGRESS, DECISIONS
/infra              # docker-compose, Dockerfiles, deploy config
Makefile
```

## Commands (keep the Makefile in sync with this list)
- `make up` / `make down` — start/stop the full local stack
- `make migrate` — run Alembic migrations
- `make seed` — generate synthetic data for a demo org and import it
- `make advance DAYS=7` — move the synthetic world forward N days (new events) for demoing successive runs
- `make test` — backend + frontend unit tests
- `make e2e` — Playwright tests
- `make check` — lint + typecheck + tests (must pass before a task is marked done)
- `make api-client` — regenerate the TypeScript API client from OpenAPI

## Non-negotiable engineering rules
1. **Money is integer paise** (`BIGINT`) everywhere in storage and APIs, plus an ISO currency code.
   Never floats for stored money. Engine internals may use float64 arrays; round at the boundary.
   Display with `Intl.NumberFormat('en-IN')` and lakh/crore compact formatting (helper in `/web/lib/money.ts`).
2. **All timestamps are UTC `timestamptz`.** Each org has a `timezone` and `fiscal_year_start_month`
   (default 4 = April). All fiscal-period logic goes through one module: `app/core/fiscal.py`.
3. **Every tenant table has `org_id`** and an RLS policy. Every request sets `app.current_org_id`.
   Write a test for every new table proving cross-tenant reads return nothing.
4. **Deal history is append-only.** `deal_events` rows are never updated or deleted, except by
   the organization-purge function (SPEC §4.4) when a whole org is deleted.
5. **Snapshots and forecast runs are immutable and reproducible.** A run records snapshot id, every
   model version id, all parameters and the RNG seed. Re-running with the same inputs must produce
   identical outputs (there is a test for this).
6. **No data leakage.** Training features are built *as of* an observation date using only events with
   `occurred_at <= observation_date`. There is a dedicated leakage test suite (see SPEC §6.1).
7. **The engine is pure.** `app/engine/**` takes DataFrames/arrays + params and returns results.
   No DB, no network, no globals. Services load data and persist results.
8. **Explanations must reconcile exactly.** The sum of all explanation components equals
   `current − previous` within ₹1. Enforced by an assertion in code and by tests.
9. Vectorize with numpy; no per-simulation Python loops. A 10k-simulation run over 2,000 open deals
   must finish in < 20 s on a laptop.
10. Type everything. No `Any` in public function signatures in `engine/`.

## Workflow for every task
1. Read the task in `docs/ROADMAP.md` and the referenced SPEC sections.
2. Mark it `🔄 in progress` in `docs/PROGRESS.md`.
3. Implement with tests. Prefer small, reviewable commits (`feat(engine): ...`, `fix(api): ...`).
4. Run `make check`. Fix everything.
5. Update `docs/PROGRESS.md` (format below) and commit.

## PROGRESS.md update format (mandatory after every task)
- Change the task's status to `✅ done` with the date.
- Add a line under "Changelog": `YYYY-MM-DD — <task id> — <one-line summary>`.
- Under "What you can see now", describe what a human can open/click to verify the task
  (URL path, command, screenshot path). Keep this section current — it is the human's view of progress.
- Add anything blocked or needing a human decision under "Needs human review".
- Update the phase progress bar (e.g. `Phase 3: ███████░░░ 7/10`).

## Definition of done (every task)
- Code + tests written; `make check` passes.
- New API endpoints appear in OpenAPI and the TS client is regenerated.
- New UI has loading, empty and error states, works in dark mode, and is usable at 375px width.
- PROGRESS.md updated.
