# Pipecast — Roadmap

Work strictly in order. Each task has an ID (e.g. `P3.2`), the SPEC sections to read, and acceptance
criteria. A task is done only when its acceptance criteria pass and `docs/PROGRESS.md` is updated.
Every phase ends with a **demo checkpoint**: something a human can open and see.

---

## Phase 0 — Foundation
**Goal:** a deployed, empty-but-real app you can log into.

| ID | Task | SPEC | Acceptance |
|---|---|---|---|
| P0.1 | Monorepo scaffold per CLAUDE.md layout; Makefile with all commands (stubs allowed); `.editorconfig`, `.gitignore`, pre-commit (ruff, prettier). First verify Docker can run the stack; if not, add `make up-native` that uses locally installed Postgres/Redis/MinIO binaries, and record which mode is used | — | `make up` (or `make up-native`) starts postgres, redis, minio, api, worker, web; `make check` runs green |
| P0.2 | Backend core: pydantic-settings config, structured logging, DB session, Alembic, health endpoint `/api/v1/health` | §2, §17 | Health returns DB + Redis status; migrations run |
| P0.3 | Tenancy: organizations, users, memberships, RLS policies, `app.current_org_id` per request/job, test helper for cross-tenant checks | §3, §4.1 | Cross-tenant read test passes for every table; app role cannot bypass RLS |
| P0.4 | Auth: signup, login, logout, refresh rotation, Google OAuth (behind a feature flag; enabled when credentials are configured), `GET /me`, roles, audit log | §3 | Auth tests incl. token rotation and revoked refresh; rate limit on login |
| P0.5 | Celery worker + beat wiring, job table, `GET /jobs/{id}` + SSE progress | §2, §14 | Dummy job reports progress to the UI live |
| P0.6 | Web: Next.js app, Tailwind, shadcn/ui, theme tokens (light/dark), ECharts theme, money formatter (lakh/crore) with tests, app shell (sidebar, top bar, org switcher, ⌘K palette), auth pages | §15.1 | Log in, switch theme, see empty Overview page; Vitest covers money formatter edge cases (0, negatives, 99,999, 1 L, 1 Cr, 1,000 Cr) |
| P0.7 | OpenAPI → TS client generation; typed fetch hooks with TanStack Query | §14 | `make api-client` regenerates; CI fails if client is stale |
| P0.8 | CI (GitHub Actions): lint, types, tests, build; staging deploy config written but not executed until a hosting account exists | §18 | Pipeline green on a PR |

**Demo checkpoint:** sign up → create org → empty dashboard in light/dark on desktop and phone width.

---

## Phase 1 — Data layer & synthetic world
**Goal:** realistic data in the system with full history, and snapshots.

| ID | Task | SPEC | Acceptance |
|---|---|---|---|
| P1.1 | Schema: segments, teams, reps, stages, accounts, deals, deal_events (append-only + dedupe), activities, invoices, payments | §4.2–4.5 | Migrations + RLS tests; DB trigger or permission prevents UPDATE/DELETE on deal_events |
| P1.2 | Synthetic generator: world, hidden truths, CSV output, `truth.json`, `advance --days N` | §16 | Deterministic with seed; summary stats printed match §16.1 table within ±15% |
| P1.3 | CSV import pipeline: upload, validate, preview, stage mapping, confirm, idempotent upsert, error CSV, template download | §5.1–5.2 | Importing the same file twice changes nothing; bad rows reported with row numbers |
| P1.4 | `make seed` and `make advance DAYS=7` end to end (generate → import) | §16 | Demo org populated; advancing adds new events |
| P1.5 | Snapshot service: build snapshot from live tables; reconstruct snapshot at any past date by event replay | §4.6 | Test: replay(now) == live state; replay at past dates matches generator's recorded state |
| P1.6 | Deals API (list with filters/sort/cursor, detail with timeline) | §14 | Rep role only sees own deals (test) |
| P1.7 | UI: Pipeline table, deal drawer with event timeline, Data page (imports, snapshots, data-quality checks), onboarding "Try with demo data" | §15.2 (3, 9, 11) | Can browse ~800 open deals smoothly; timeline shows stage moves and close-date pushes |

**Demo checkpoint:** one click creates a demo org; browse pipeline; open a deal and see its full history.

---

## Phase 2 — Forecast run engine & baseline
**Goal:** the run machinery exists and produces a first (traditional) forecast.

| ID | Task | SPEC | Acceptance |
|---|---|---|---|
| P2.1 | Tables: model_versions, forecast_runs, forecast_deal_results, forecast_scenarios, forecast_concentration | §4.7 | Migrations + RLS tests |
| P2.2 | `app/core/fiscal.py`: fiscal months/quarters/years, period keys (`FY27-Q3`), windows | §1.4 | Exhaustive tests incl. April start, January start, leap years |
| P2.3 | Run orchestration service + Celery task: snapshot → score → persist; seed handling; status/progress | §2, §11 | Run is reproducible (same inputs → identical rows) |
| P2.4 | Baseline forecaster (stage-weighted, rep close date) as the first "model" producing eb_h per deal and scenario rows (mean only) | §11.2 | Numbers match a hand-computed fixture |
| P2.5 | Runs API + latest endpoint | §14 | — |
| P2.6 | UI: Overview hero cards (horizon toggle), Runs list, "Run forecast now" button with live progress | §15.2 (1) | Clicking run shows progress then new numbers |

**Demo checkpoint:** press "Run forecast" → see 30/60/90 baseline numbers; runs list grows.

---

## Phase 3 — Win-probability model
| ID | Task | SPEC | Acceptance |
|---|---|---|---|
| P3.1 | Point-in-time feature builder + observation sampler | §6 | Leakage test suite (a)(b)(c) passes |
| P3.2 | LightGBM training, isotonic calibration, metrics, artifact storage, model registry, promotion rule | §7 | AUC ≥ 0.75 on synthetic holdout; beats stage baseline on Brier |
| P3.3 | Cold-start fallback model | §7 | Org with 100 closed deals gets fallback + "limited history" flag |
| P3.4 | SHAP reason codes + human text templates | §7 | Each open deal has ≤3 reason codes with readable text |
| P3.5 | Lost-deal analytics + zombie flag | §7.1 | Zombie list non-empty on demo data and matches rule |
| P3.6 | Integrate into runs (p_win per deal; eb_h still uses rep dates until Phase 4) | §11 | — |
| P3.7 | UI: model p_win vs stage prob in table, reason codes in drawer, zombie view, Models page (metrics, reliability diagram) | §15.2 (3, 8) | — |

**Demo checkpoint:** see which "Negotiation" deals are really at 15%, and why.

---

## Phase 4 — Timing, slippage, seasonality, amount realization
| ID | Task | SPEC | Acceptance |
|---|---|---|---|
| P4.1 | Time-to-close AFT model; per-deal daily `close_cdf` | §8.1 | Median predicted cycle by segment within ±20% of truth |
| P4.2 | Seasonality multipliers + application; quarter-end uplift test | §8.2 | ≥10/12 months within ±0.2 of truth |
| P4.3 | Slippage probability + risk flag + slippage analytics | §8.3 | — |
| P4.4 | Amount realization factor | §8.4 | Learned ratio ≈ 0.93 ± 0.03 on demo |
| P4.5 | Integrate: eb_h = amount × realization × p_win × close_cdf[h] | §11 | — |
| P4.6 | UI: close-date probability curve in drawer; slippage-risk view; seasonality chart on Forecast page | §15.2 | — |

**Demo checkpoint:** forecast is now timing-aware; see a deal's probability of closing by each date.

---

## Phase 5 — Salesperson calibration
| ID | Task | SPEC | Acceptance |
|---|---|---|---|
| P5.1 | Weekly historical rep snapshots + scorecard metrics + labels + bootstrap CIs | §9.1 | — |
| P5.2 | Probability offset δ_r and timing multiplier τ_r (shrinkage) as `rep_calibration` model | §9.2 | Spearman(scorecard bias ratio, true optimism) ≥ 0.6 and Spearman(δ, optimism) ≤ −0.4 |
| P5.3 | Apply in runs; store `rep_adjust_logit` per deal | §4.7 | — |
| P5.4 | UI: Reps page (scorecards, optimism↔sandbagging scale with CI), rep detail, manager/rep permissions | §15.2 (5) | Rep sees only own scorecard (test) |

**Demo checkpoint:** see who is optimistic, who sandbags, and how much the forecast corrects for it.

---

## Phase 6 — Scenario simulation & concentration
| ID | Task | SPEC | Acceptance |
|---|---|---|---|
| P6.1 | Common/segment factor estimation (`common_factor` model) | §11 | — |
| P6.2 | Vectorized Monte Carlo with re-centering; booked targets (horizons + fiscal periods incl. actuals to date) | §11 | Sim mean within 1% of analytic sum (test); 10k sims × 2k deals < 20 s; reproducible |
| P6.3 | Concentration metrics + top-3-lost stress test + risk label | §11.1 | — |
| P6.4 | UI: hero range band (Worst/Expected/Best + P50), distribution histogram, forecast trend with band, concentration gauge, stress result | §15.2 (1, 4) | — |

**Demo checkpoint:** the headline — "Next 90 days: ₹18.4 Cr expected, ₹14.1–22.9 Cr range, concentration: high."

---

## Phase 7 — Cash realization
| ID | Task | SPEC | Acceptance |
|---|---|---|---|
| P7.1 | Payment delay model (segment distribution + account shrinkage + uncollected probability) | §10 | Segment delay means within ±20% of truth |
| P7.2 | Collected revenue in simulation incl. existing receivables; analytic ec_h via convolution | §10, §11 | Sim/analytic agreement within 1% |
| P7.3 | Late-collection risk list, receivables aging | §10 | — |
| P7.4 | UI: Cash page; booked/collected toggle everywhere | §15.2 (6) | — |

**Demo checkpoint:** "We'll book ₹18 Cr but only collect ₹11 Cr in 90 days — here are the ₹3 Cr at risk."

---

## Phase 8 — Forecast change explanation (core differentiator)
| ID | Task | SPEC | Acceptance |
|---|---|---|---|
| P8.1 | Counterfactual run (A's models on B's snapshot), analytic only | §12.2 | — |
| P8.2 | Window-roll component using stored daily CDFs | §12.3 | — |
| P8.3 | Deal classification + exact Shapley over input groups (vectorized batch scoring) | §12.4 | Hypothesis test: Σ components == ΔE within ₹1 on 200 random run pairs |
| P8.4 | Model-component Shapley (B vs C) | §12.5 | Swapping no models → all model components 0 |
| P8.5 | Range change analysis | §12.6 | — |
| P8.6 | Narrative templates (lakh/crore, deal names) | §12.8 | Golden-file tests for 10 scenarios (rise, fall, flat, model-driven, whale slip…) |
| P8.7 | Auto-explanation after scheduled runs; on-demand API with caching | §12.9, §14 | — |
| P8.8 | UI: What-changed page — run pickers, clickable waterfall, deal side panel with Shapley breakdown, factor view, range card; narrative on Overview | §15.2 (2) | E2E test: advance synthetic world 7 days, run, open /changes, waterfall reconciles |
| P8.9 | Scripted demo scenario in the generator: `advance` with forced events (whale slips, deal lost, new big deal, rep goes silent) to showcase explanations | §16 | — |

**Demo checkpoint:** advance a week → run → "Expected 90-day revenue fell ₹1.2 Cr, mainly because…" with a reconciling waterfall.

---

## Phase 9 — Accuracy, backtesting, monitoring
| ID | Task | SPEC | Acceptance |
|---|---|---|---|
| P9.1 | Accuracy table fill on window maturity (scheduled) | §13 | — |
| P9.2 | Backtest runner (reconstruct snapshots, retrain with cutoff, evaluate) as a job | §13 | Coverage 70–90% on demo; lift over baseline reported |
| P9.3 | Drift monitoring + admin alerts | §13 | — |
| P9.4 | UI: Accuracy page, backtest launcher and results | §15.2 (7) | — |

**Demo checkpoint:** "Over the last 12 months our forecast was within 8% vs the CRM's 27%."

---

## Phase 10 — CRM & billing integrations
| ID | Task | SPEC | Acceptance |
|---|---|---|---|
| P10.1 | Adapter protocol, canonical models, sync orchestration, cursors, backoff | §5.3 | Contract tests with recorded fixtures (VCR-style) |
| P10.2 | HubSpot adapter (OAuth, deals, property history, stages/pipelines, owners, engagements) | §5.3 | Sync of a HubSpot test account produces a valid snapshot |
| P10.3 | Zoho CRM adapter | §5.3 | same |
| P10.4 | Salesforce adapter | §5.3 | same |
| P10.5 | Billing: Zoho Books + CSV invoices/payments | §4.5 | — |
| P10.6 | Field & stage mapping UI; connect/disconnect; sync status; optional write-back | §15.2 (9) | — |

**Demo checkpoint:** connect a HubSpot test portal and get a forecast from live data.

---

## Phase 11 — Production hardening & launch
| ID | Task | SPEC | Acceptance |
|---|---|---|---|
| P11.1 | Weekly digest (email + Slack) | §15.3 | — |
| P11.2 | Performance: load test with 20k open deals; indexes; query plans | §17 | Meets §17 targets |
| P11.3 | Security review: RLS audit, OWASP checklist, secret handling, dependency scanning | §3 | — |
| P11.4 | Org deletion + data export | §17 | — |
| P11.5 | Observability: Sentry, metrics, alerting; backups verified by a restore drill | §17 | — |
| P11.6 | Production deploy (Render/Vercel/R2), custom domain, docs site / README, landing page | §18 | — |
| P11.7 | Polish pass: empty states, onboarding copy, accessibility (axe), mobile | §15 | Lighthouse a11y ≥ 95 |

**Demo checkpoint:** a production URL a real sales team could sign up to.
