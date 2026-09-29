# Pipecast — Product & Technical Specification

Version 1.0 · Source of truth for implementation. Section numbers are referenced from ROADMAP.md.

---

## 1. Product overview

### 1.1 Problem
CRM forecasts are usually `Σ deal_amount × fixed_stage_probability`. They inherit every bias in the
pipeline: optimistic reps leave dead deals in late stages, cautious reps sandbag, deals that have been
silent for weeks are still counted, close dates slip repeatedly, big deals dominate, and signed deals
are paid late. Leadership discovers the gap at period end.

### 1.2 Solution
A forecasting engine that learns from history how deals *actually* behave, produces a probabilistic
range (worst / expected / best) for booked and collected revenue, and — critically — **explains every
change in the forecast** in terms of specific deals and specific model factors.

### 1.3 Users and roles
| Role | Sees | Can do |
|---|---|---|
| `owner` | Everything, billing | Everything incl. delete org |
| `admin` | Everything | Manage users, integrations, settings, trigger training |
| `finance` | All forecasts, cash views, all deals (read) | Export, run forecasts |
| `manager` | Their team's deals + org-level forecast | Run forecasts, view rep scorecards for their team |
| `rep` | Their own deals, their own scorecard, org headline forecast | View only |
| `viewer` | Org-level dashboards | View only |

### 1.4 Glossary
- **Deal / opportunity:** a potential sale with an amount, stage, owner, expected close date.
- **Booked revenue:** value of deals marked won with `closed_at` inside the window.
- **Collected revenue:** cash received (payments) with `paid_at` inside the window. Includes collections
  on invoices that already exist (receivables) plus invoices from deals won in the future.
- **Snapshot:** a frozen copy of all deal/account/rep/invoice state at an instant (`as_of`).
- **Forecast run:** the result of applying a specific set of model versions to a snapshot.
- **Horizon:** 30, 60 or 90 days, **cumulative** from `as_of` (60-day includes the first 30).
- **Fiscal year naming:** a fiscal year is named by the calendar year in which it **ends**, as `FY` + two digits
  (Apr 2026–Mar 2027 = `FY27`; for a January-start org, Jan–Dec 2026 = `FY26`). Period keys: `FY27-Q3`, `FY27-M07`.
- **Fiscal period target:** a calendar-anchored period (fiscal month/quarter/year). Its forecast is
  `actual booked so far in the period + expected from open deals in the rest of the period`.
- **Scenario outputs:** Worst = P10, Expected = **mean**, Best = P90 of the simulated distribution.
  P50 (median) is also stored and shown as secondary. *Expected is the mean, not the median, because
  means are additive across deals — this is what makes exact change attribution possible (§11).*

---

## 2. Architecture

```
            ┌─────────── Next.js web app ───────────┐
            │ dashboards · what-changed · deals ... │
            └──────────────┬────────────────────────┘
                           │ REST (JSON, OpenAPI)
┌──────────────────────────▼──────────────────────────────┐
│ FastAPI  (auth, tenancy, validation, services)          │
└───────┬───────────────────────────────┬─────────────────┘
        │ enqueue                       │ SQL (RLS)
┌───────▼────────┐   ┌──────────┐  ┌────▼───────┐  ┌────────┐
│ Celery workers │──▶│  Engine  │  │ PostgreSQL │  │ MinIO/ │
│ + beat (cron)  │   │ (pure)   │  │            │  │  S3    │
└───────┬────────┘   └──────────┘  └────────────┘  └────────┘
        │ adapters
┌───────▼───────────────────────────────┐
│ CSV · HubSpot · Zoho CRM · Salesforce │
│ Billing: CSV · Zoho Books · Razorpay  │
└───────────────────────────────────────┘
```

**Daily pipeline (per org, Celery beat, 02:00 org-local time):**
`sync integrations → build snapshot → (weekly: retrain candidate models) → forecast run →
explanation vs previous run → accuracy update for matured windows → notify subscribers`.

Users can also trigger a run manually (it creates a fresh snapshot first).

---

## 3. Multi-tenancy, auth, security

- Shared database, shared schema. Every tenant table has `org_id UUID NOT NULL` + index.
- **RLS:** `CREATE POLICY tenant_isolation ON <table> USING (org_id = current_setting('app.current_org_id', true)::uuid)`.
  The `true` (missing_ok) argument makes an unset org id return **no rows** instead of raising an error.
  **Exception — `memberships`:** before an org is selected (login, org switcher) a user must see their own
  memberships, so this table gets an additional policy `USING (user_id = current_setting('app.current_user_id', true)::uuid)`.
  The API sets `app.current_user_id` for every authenticated request.
  The API sets `SET LOCAL app.current_org_id` inside each request transaction. Workers do the same per job.
  The app DB role is **not** a superuser and does not bypass RLS. Migrations run as a separate owner role.
- **Auth:** email+password (argon2id) and Google OAuth. Session = signed JWT in an httpOnly, Secure,
  SameSite=Lax cookie (15 min access + 30 day rotating refresh token stored hashed in DB).
  Users may belong to multiple orgs; active org chosen via `X-Org-Id` header validated against membership.
- **Rep-level scoping:** `rep` role queries are additionally filtered by `owner_rep_id IN (reps linked to user)`;
  `manager` by team. Implement in the service layer with tests.
- **Secrets:** CRM tokens encrypted with Fernet (key from env `ENCRYPTION_KEY`), never returned by the API.
- **Audit log:** logins, role changes, integration changes, manual runs, exports, settings changes.
- Rate limiting on auth endpoints; CSV upload max 50 MB; strict content-type checks.

---

## 4. Data model (PostgreSQL)

All tables: `id UUID PK default gen_random_uuid()`, `org_id UUID NOT NULL` (except `users`),
`created_at timestamptz default now()`. Money = `BIGINT` paise. Listed columns are the minimum.

### 4.1 Tenancy & identity
- `organizations(id, name, slug, currency char(3) default 'INR', timezone default 'Asia/Kolkata',
  fiscal_year_start_month smallint default 4, settings jsonb)`
- `users(id, email unique, name, password_hash null, google_sub null, is_active)`
- `memberships(org_id, user_id, role, rep_id null)` unique(org_id,user_id)
- `refresh_tokens(user_id, token_hash, expires_at, revoked_at)`
- `audit_log(org_id, user_id, action, target_type, target_id, metadata jsonb, at)`

### 4.2 Reference data
- `segments(org_id, code, name)` — defaults seeded: `SMB`, `MID`, `ENT`, `GOV` (Government/PSU)
- `teams(org_id, name, manager_user_id null)`
- `sales_reps(org_id, external_id, name, email, team_id, hired_at, is_active)`
- `stages(org_id, external_id, name, sort_order, default_probability numeric(4,3), is_won, is_lost, is_active)`
- `accounts(org_id, external_id, name, segment_id, industry, region, payment_terms_days int default 30,
  is_customer bool, first_won_at null)`

### 4.3 Deals — current state
`deals(org_id, external_id, account_id, owner_rep_id, name, amount_paise, currency, stage_id,
forecast_category enum(pipeline,best_case,commit,omitted,closed), rep_probability numeric(4,3) null,
expected_close_date date, status enum(open,won,lost), closed_at null, loss_reason text null,
deal_type enum(new_business,expansion,renewal), source text, last_activity_at null, created_in_crm_at,
updated_at)` unique(org_id, external_id)

### 4.4 Deal history — append-only
`deal_events(org_id, deal_id, event_type, field text null, old_value jsonb, new_value jsonb,
occurred_at timestamptz, source enum(csv,hubspot,zoho,salesforce,synthetic,manual), ingested_at)`

`event_type ∈ {created, stage_changed, amount_changed, close_date_changed, owner_changed,
probability_changed, forecast_category_changed, won, lost, reopened}`.
Index `(org_id, deal_id, occurred_at)`. **Never update or delete rows** — enforced by a trigger that rejects
UPDATE/DELETE. **Sole exception: organization deletion (§17).** It runs through a `SECURITY DEFINER`
function `purge_organization(org_id)` owned by the migration role, which sets a transaction-local flag
(`app.purging_org = <org_id>`) that the trigger checks; the flag only permits deleting rows of that org.
The app role cannot set the flag directly (only via the function, callable by the org-deletion job). Re-imports are idempotent via a
`dedupe_key` (hash of deal external id + field + new_value + occurred_at) with a unique index.

`activities(org_id, deal_id, type enum(call,email,meeting,note,task), occurred_at)` — only counts/timestamps
are needed, never content.

### 4.5 Billing
- `invoices(org_id, external_id, deal_id null, account_id, amount_paise, issued_at, due_at, status enum(open,paid,partially_paid,written_off))`
- `payments(org_id, invoice_id, amount_paise, paid_at)`

### 4.6 Snapshots
- `snapshots(org_id, as_of timestamptz, created_at, data_hash text, row_counts jsonb, trigger enum(scheduled,manual,backtest))`
- `snapshot_deals(snapshot_id, org_id, deal_id, <every column of deals>, days_in_stage int,
  n_close_date_pushes int, total_push_days int, activity_count_14d int, activity_count_30d int)`
- `snapshot_invoices(snapshot_id, org_id, invoice_id, amount_paise, outstanding_paise, issued_at, due_at, account_id)`

Snapshots are the ONLY input to forecast runs. For backtests, snapshots at past dates are
**reconstructed from `deal_events`** (state = replay of events with `occurred_at <= as_of`). The replay
function lives in `app/services/snapshots.py` and is also used by the feature builder. A test asserts
that reconstructing "now" from events equals the live `deals` table.

### 4.7 Models & runs
- `model_versions(org_id, model_type enum(win,timing,rep_calibration,seasonality,payment_delay,amount_realization,common_factor),
  version int, status enum(candidate,active,retired), trained_at, training_cutoff timestamptz,
  params jsonb, metrics jsonb, artifact_uri text)` unique(org_id, model_type, version)
- `forecast_runs(org_id, snapshot_id, as_of, model_bundle jsonb {model_type: model_version_id},
  horizons int[] default {30,60,90}, n_simulations int default 10000, seed bigint, status enum(queued,running,succeeded,failed),
  error text, started_at, finished_at, triggered_by user_id null, trigger enum(scheduled,manual,backtest,counterfactual), summary jsonb)`
- `forecast_deal_results(run_id, org_id, deal_id,
  p_win_model numeric, rep_adjust_logit numeric, p_win numeric,
  close_cdf real[]            -- P(close by day k | win) for k = 1..365, daily; used for any window
  expected_amount_paise bigint -- amount × realization factor
  eb_30, eb_60, eb_90 bigint  -- expected booked contribution per horizon (paise)
  ec_30, ec_60, ec_90 bigint  -- expected collected contribution per horizon
  p_slip numeric              -- P(close after rep expected_close_date | win)
  reason_codes jsonb          -- top SHAP drivers [{feature, direction, text, impact}]
  risk_flags text[]           -- zombie, slipping, whale, late_payer, stale, pushed_repeatedly
)` PK(run_id, deal_id)
- `forecast_receivable_results(run_id, org_id, invoice_id, ec_30, ec_60, ec_90)`
- `forecast_scenarios(run_id, org_id, target text, metric enum(booked,collected), mean, p10, p50, p90,
  stdev, histogram jsonb)` — `target` is `h30|h60|h90` or a fiscal period key like `FY27-Q3`, `FY27-M07`
- `forecast_concentration(run_id, org_id, target, hhi, effective_n, top1_share, top5_share, stress_top3_lost_mean, stress_top3_lost_p10, by_account jsonb)`
- `forecast_explanations(org_id, from_run_id, to_run_id, target, metric, previous_value, current_value,
  components jsonb, deal_contributions jsonb, range_change jsonb, narrative text, created_at)`
- `forecast_accuracy(org_id, run_id, target, metric, window_end, actual, mean, p10, p50, p90,
  abs_pct_error, within_p10_p90 bool, baseline_value, computed_at)`

### 4.8 Integrations & jobs
- `integrations(org_id, provider, status, credentials_enc bytea, field_mapping jsonb, stage_mapping jsonb, last_synced_at, sync_cursor jsonb)`
- `import_jobs(org_id, kind, status, file_uri, stats jsonb, errors jsonb, created_by)`
- `notification_subscriptions(org_id, user_id, channel enum(email,slack), config jsonb)`

---

## 5. Data ingestion

### 5.1 Canonical import format (CSV)
Five files (zip or individually): `accounts.csv`, `reps.csv`, `deals.csv`, `deal_history.csv`, `invoices_payments.csv`.
Column names follow Salesforce conventions where possible (`Id`, `AccountId`, `OwnerId`, `Name`, `Amount`,
`StageName`, `CloseDate`, `Probability`, `ForecastCategoryName`, `IsWon`, `IsClosed`, `CreatedDate`).
`deal_history.csv` columns: `OpportunityId, Field, OldValue, NewValue, CreatedDate`.
Publish a template zip at `GET /imports/template`.

### 5.2 Import pipeline
Upload → store raw file in object storage → validate (schema, types, referential integrity, dates,
negative amounts, unknown stages) → preview (row counts, first errors, stage mapping UI) → user confirms
→ upsert current-state tables + append events (idempotent) → build snapshot → enqueue forecast.
Errors are reported per row with a downloadable error CSV. Imports never partially apply: one transaction.

### 5.3 CRM adapters (Phase 10)
Order: **HubSpot first** (free developer test accounts, good deal-property history API), **Zoho CRM second**
(strong Indian market), **Salesforce third**. Each adapter implements:
```python
class CrmAdapter(Protocol):
    def list_stages(self) -> list[CanonicalStage]: ...
    def iter_accounts(self, since: datetime | None) -> Iterator[CanonicalAccount]: ...
    def iter_reps(self) -> Iterator[CanonicalRep]: ...
    def iter_deals(self, since: datetime | None) -> Iterator[CanonicalDeal]: ...
    def iter_deal_history(self, since: datetime | None) -> Iterator[CanonicalDealEvent]: ...
    def iter_activities(self, since: datetime | None) -> Iterator[CanonicalActivity]: ...
```
OAuth2 connect flow, incremental sync with stored cursor, backoff on 429, first sync backfills full history.
Optional write-back (behind a toggle): custom deal fields `pipecast_win_probability`, `pipecast_risk`.

---

## 6. Feature engineering (point-in-time)

### 6.1 Observation sampling for training
**Win model (label = eventual win/loss):** only deals with a known outcome can be labelled, and
restricting to closed deals would over-represent short-cycle deals. So use a **cohort cutoff**: include deals
`created_in_crm_at <= training_cutoff − c_seg`, where `c_seg` is the segment's 90th-percentile won cycle length
(computed on the training data). Deals in that cohort still open at the cutoff are excluded (they are few by
construction); log the excluded share in the model metrics. The timing model uses a different approach
(censoring, §8.1).

For every labelled deal, create observations every 7 days from
`created_in_crm_at` until the day before `closed_at` (cap 52 per deal; weight each observation by
`1/n_observations_of_deal` so long deals don't dominate). For each observation date `t`, reconstruct the
deal state from `deal_events` with `occurred_at <= t`.

**Leakage tests (mandatory):** (a) shuffle future events and assert features at `t` unchanged;
(b) assert no feature references `closed_at`, `status`, `loss_reason` or post-`t` events;
(c) model trained with cutoff T scores identically regardless of data added after T.

### 6.2 Feature list (as of `t`)
| Feature | Notes |
|---|---|
| `stage_order`, `stage_default_prob` | from stages table |
| `deal_age_days` | t − created |
| `days_in_stage` | since last stage_changed |
| `days_since_activity` | cap 365; null → since created |
| `activity_14d`, `activity_30d` | counts |
| `n_close_pushes`, `total_push_days` | close_date_changed events moving later |
| `days_to_expected_close` | may be negative (overdue) |
| `n_stage_regressions` | moves to an earlier stage |
| `log_amount`, `amount_vs_segment_median` | median computed on training data only |
| `n_amount_decreases` | |
| `segment`, `deal_type`, `source` | categorical |
| `rep_probability`, `forecast_category` | rep-entered signals; null-safe |
| `rep_tenure_days` | |
| `rep_trailing_win_rate` | rep's win rate on deals closed in the 365 days before t, empirical-Bayes smoothed toward team rate (k=20) |
| `account_is_customer`, `account_prior_wins` | as of t |
| `expected_close_fiscal_month` | 1..12 relative to fiscal year start |

Feature builder is a pure function: `build_features(snapshot_like_df, as_of, reference_stats) -> DataFrame`,
used identically for training observations and for scoring a live snapshot.

---

## 7. Win-probability model (`engine/win`)

- **Target:** deal eventually won (`1`) vs lost (`0`). Time-independent; timing is handled in §8.
- **Model:** LightGBM binary classifier (categoricals native), `num_leaves=31`, `learning_rate=0.05`,
  early stopping on validation log-loss, `min_data_in_leaf=50`. Monotone constraints:
  `days_since_activity` ↓, `n_close_pushes` ↓, `stage_order` ↑.
- **Split:** time-based. Train on observations of deals closed before `cutoff − 180d`; calibrate + validate
  on deals closed in the last 180 days. Group by deal (no deal in both sets).
- **Calibration:** isotonic regression fitted on the validation set. Store raw and calibrated.
- **Metrics stored:** AUC, log-loss, Brier, ECE (10 bins), reliability table, comparison vs stage-default baseline.
- **Promotion rule:** candidate becomes active only if Brier ≤ active model's Brier on the same holdout
  (or no active model exists). Admin can force-promote. Every promotion is audited.
- **Reason codes:** SHAP TreeExplainer on the raw model; top 3 absolute contributors per deal mapped to
  human text via a template table (e.g. `days_since_activity` high → "No activity for 26 days").
- **Cold start:** if an org has < 200 closed deals, use a Bayesian fallback: stage-default probability
  adjusted by segment win-rate ratio and inactivity/push penalties with fixed global coefficients
  (documented in code). Flag the org as "limited history" in the UI.

### 7.1 Lost-deal patterns (analytics, not a separate model)
- Loss rate by stage of exit and by segment; distribution of `loss_reason`.
- Hazard of loss vs `days_since_activity` (Kaplan–Meier style curve).
- **Zombie rule:** open deal with `p_win < 0.5 × stage_default_prob` AND `days_since_activity > 21`.
- Surface "deals that look like past losses": top-N open deals by SHAP-negative contribution.

---

## 8. Timing, slippage, seasonality (`engine/timing`)

### 8.1 Time-to-close given win
- Target: days from observation `t` to `closed_at`, for observations of deals that were **won**.
- **Censoring:** include observations of deals still **open** at the training cutoff as right-censored
  (duration = cutoff − t, event = 0). Deals that were **lost** are also treated as censored at their loss date
  (they never reached a win). This avoids learning cycles that are too short — critical for GOV (~210-day
  cycles) with only ~3 years of history. `close_cdf` is therefore `P(T ≤ k | would win)`.
- Model: `lifelines.LogNormalAFTFitter` (compare Weibull AFT by AIC; keep the better) with covariates:
  segment, log_amount, stage_order, days_in_stage, n_close_pushes, days_to_expected_close (clipped −90..365),
  deal_type.
- Output per open deal: `close_cdf[k] = P(T ≤ k | win)` for k = 1..365 (float32 array).
- **Overdue deals** (expected close in the past): the model handles this via `days_to_expected_close < 0`;
  additionally floor time-to-close at 1 day.

### 8.2 Seasonality
- Estimate monthly multipliers `s_m` (fiscal month m=1..12) = observed won-deal closes in month m ÷
  expected closes under a model without seasonality, averaged over available years, shrunk toward 1
  with weight `n_years/(n_years+0.5)` (≈0.86 with 3 years), normalized so mean(s)=1.
- Apply by reweighting the daily close density: `f'(k) ∝ f(k) × s_{month(as_of+k)}`, renormalized over
  k=1..365 and the tail beyond 365 kept as-is. Stored as its own model version so its effect is attributable.
- Also compute a quarter-end uplift for the last 10 days of each fiscal quarter if it is significant (bootstrap CI excludes 1).

### 8.3 Slippage
- `p_slip = 1 − close_cdf[days_to_expected_close]` when expected close is in the future; `1.0` if overdue.
- "Slipping" risk flag when `p_slip > 0.6` and `eb_30 > 0` would have been large under the rep's date.
- Slippage analytics page: push counts distribution, average push size by segment and deal size band.

### 8.4 Amount realization
- Ratio `won_amount / amount_at_observation` for won deals, median by segment × stage band.
  Expected amount = amount × ratio (clip 0.5–1.5). Separate model version (so discounting is attributable).

---

## 9. Salesperson calibration (`engine/reps`)

### 9.1 Scorecard metrics (per rep, per team, per org; trailing 12 months, recomputed weekly)
Using historical snapshots (weekly, reconstructed) of each rep's open deals:
- **Commit accuracy:** for deals in `commit` category with expected close in period P: won-in-P value ÷ committed value.
- **Probability bias ratio:** Σ(rep_probability × amount) ÷ Σ(won amount) over deals closed in the window.
  (Use stage default where rep_probability is null.)
- **Brier score** of rep_probability vs outcome.
- **Close-date accuracy:** share of won deals that closed in the same fiscal month as the rep predicted
  90 days before close; mean absolute close-date error in days.
- **Label:** `optimistic` if bias ratio > 1.15, `sandbagging` if < 0.85, else `calibrated`;
  `insufficient_data` if < 15 closed deals. Show a 90% bootstrap CI for the ratio.

### 9.2 Correction applied in forecasts
- **Data split (avoid double-dipping):** the time-ordered labelled data is split into three consecutive
  blocks: oldest → train the win model; middle → fit isotonic calibration; newest → fit rep offsets δ_r and
  τ_r. When fewer than 200 labelled deals fall in the newest block, merge middle+newest and use 5-fold
  cross-fitting by deal for δ_r (log this in model metrics).
- **Probability:** per-rep logit offset `δ_r`. Fit a logistic regression on the rep-calibration block:
  `logit P(win) = logit(p_win_model) + δ_r` with L2 penalty (equivalent to shrinking δ toward 0;
  choose penalty by CV). Apply `p_win = sigmoid(logit(p_win_model) + δ_r)`. New reps → δ=0.
- **Timing:** per-rep time-scale multiplier `τ_r` (AFT scale adjustment) from residuals of the timing model,
  shrunk toward 1 with weight `n/(n+20)`.
- Both stored in the `rep_calibration` model version. The UI shows δ as "confidence adjustment"
  (e.g. "Deals from Rahul are discounted ~18% vs model").

---

## 10. Cash realization (`engine/cash`)

- Due date = close date + account `payment_terms_days` (invoice assumed issued at close unless the org
  setting `invoice_lag_days` > 0).
- **Delay model:** `delay = paid_at − due_at` in days (can be negative). Segment-level empirical
  distribution (from paid invoices) + account-level mean shift shrunk toward 0 with weight `n/(n+5)`.
  `P(uncollected within 180 days past due)` by segment modelled separately (Beta-binomial).
- **Collected forecast** = collections from (a) existing open receivables in the snapshot and (b) deals
  that win in the simulation.
- **Late-collection risk list:** receivables and likely-to-win deals whose expected collection date falls
  outside the horizon they were booked in, sorted by amount; plus accounts with worsening delay trend.

---

## 11. Scenario simulation (`engine/simulate`)

Inputs: per-deal `p_win`, `close_cdf` (seasonality + rep-timing adjusted), expected amount, account,
segment, payment params; receivables; `n_sims` (default 10,000); `seed`.

Per simulation `s` (fully vectorized as `[n_sims × n_deals]` arrays, chunked if memory > 1 GB):
1. **Correlation:** draw a common factor `z_s ~ N(0, σ_c²)` and a segment factor `z_{s,g} ~ N(0, σ_g²)`.
   `logit p_{s,d} = logit p_d + z_s + z_{s,g(d)}`. σ_c, σ_g are estimated from historical dispersion of
   realized vs predicted monthly win value (method of moments; floor 0.1, default 0.3/0.2 if too little history).
   Stored as `common_factor` model version. *Important:* after adding factors, re-center so that the
   mean over the factor distribution of `sigmoid(logit p + z)` equals `p` (solve per deal with 5 Newton
   steps, or use the probit approximation) — this keeps the simulated mean equal to the analytic expected value.
2. Win draw: `U < p_{s,d}`.
3. Close day: inverse-CDF sample from `close_cdf` using a uniform; beyond 365 → outside all horizons.
4. Amount = expected amount (v1: deterministic; optional lognormal noise v2).
5. Collection day = close day + terms + sampled delay (or never, with P(uncollected)).
6. Receivables: collection day sampled similarly from their due dates.

Aggregate for each target (h30, h60, h90, current & next fiscal month and quarter):
booked and collected totals → mean, P10, P50, P90, stdev, 50-bin histogram.
Fiscal period targets add actual booked/collected to date.

**Analytic expected values** (used for attribution, must match simulation mean within 1% — test):
`eb_h(d) = amount_d × realization_d × p_win_d × close_cdf_d[h]`;
`ec_h(d) = amount × realization × p_win × P(close + terms + delay ≤ h)` computed by discrete convolution.

### 11.1 Concentration risk
- Deal-level shares `w_d = eb_h(d) / Σ eb_h`. HHI = Σ w², effective number of deals = 1/HHI.
- Top-1 and top-5 share; same at account level.
- **Stress test:** rerun simulation (same seed) with the top-3 deals by `eb_h` forced lost → mean and P10.
- Risk label: `high` if top-5 share > 50% or effective_n < 8; `medium` if > 30% or < 15; else `low`.

### 11.2 Baseline
Every run also computes the traditional forecast: `Σ amount × stage_default_probability` for open deals
with rep expected close date inside the window. **Open deals whose expected close date is already in the
past are counted in every horizon** (as most CRMs' naive forecasts do) — this is the behaviour Pipecast is
meant to beat, so the baseline must reproduce it. Stored in `summary.baseline` and used in accuracy comparisons.

---

## 12. Forecast change explanation (`engine/explain`) — the core differentiator

### 12.1 Goal
Given two runs A (earlier) and B (later) and a target (h30/h60/h90 or a fiscal period) and metric
(booked/collected), decompose `ΔE = E_B − E_A` of the **expected (mean)** forecast into named
components that sum **exactly** to ΔE, with deal-level drill-down, plus an explanation of how the
range (P10/P90) changed.

### 12.2 Separate data change from model change
Compute a **counterfactual run C = models of A applied to snapshot of B** (analytic expected values only,
no simulation; stored with `trigger=counterfactual`).
- `ΔE = (E_C − E_A)` **[what changed in the pipeline & time]** `+ (E_B − E_C)` **[model recalibration]**.

### 12.3 Target alignment
- **Fiscal period targets:** `E = actual_to_date + Σ_d expected_remaining(d)`. Comparable across runs directly.
- **Rolling horizons:** windows differ (A: (t_A, t_A+h], B: (t_B, t_B+h]). Add a **window roll** component:
  `W = E_A' − E_A` where `E_A'` evaluates run A's per-deal distributions on B's window, **unconditionally**:
  `P(t_B − t_A < T ≤ t_B − t_A + h)` from A's stored daily `close_cdf`. It uses **only run A's data** — no
  conditioning on anything observed in B.
- **The "previous" value for every later step is `E_A'`, not `E_A`.** Deal-level comparisons in §12.4 use
  `E_A'(d)` wherever the table says `E_A(d)`, so that `E_A + W + Σ(data components) + Σ(model components) = E_B` exactly.
  For fiscal-period targets there is no window roll (`E_A' = E_A`).
- For rolling targets, a deal won between A and B necessarily closed **before** B's window starts, so it
  always falls in "Won before window" (contribution `−E_A'(d)`). "Won (vs expectation)" applies to
  fiscal-period targets only.

### 12.4 Deal-level data decomposition (C vs A)
Classify each deal in the union of A and B:
| Case | Contribution | Component |
|---|---|---|
| Open in B only, created after A | `+E_C(d)` | **New deals** |
| Open in B only, existed but excluded in A (e.g. reopened, re-mapped stage) | `+E_C(d)` | **Reopened / added** |
| Open in A, won in B, closed inside target window (fiscal targets only) | `actual_amount − E_A'(d)` | **Won (vs expectation)** |
| Open in A, won in B, closed outside window (incl. all rolling-target wins) | `−E_A'(d)` | **Won outside window** |
| Open in A, lost in B | `−E_A'(d)` | **Lost deals** |
| Open in A, deleted/omitted in B | `−E_A'(d)` | **Removed / omitted** |
| Open in both | `E_C(d) − E_A'(d)` split by Shapley (below) | Stage moves, close-date changes, amount changes, owner changes, aging & inactivity, activity increase |

**Shapley split for deals open in both.** Shapley players are groups of **raw inputs**, never derived
features. For each combination, the raw inputs are mixed (A-value or C-value per group) and **all features
are recomputed from the mixed raw inputs** with the normal feature builder. This way every feature is fully
determined by the players, and a derived feature that depends on two causes is split automatically
(e.g. `days_to_expected_close = expected_close_date − as_of` depends on both `close_date` and `aging`).
k ≤ 7 groups:
1. `stage` — the deal's stage history (stage events up to the as-of date)
2. `close_date` — the deal's close-date history (expected_close_date, push events)
3. `amount` — the deal's amount history
4. `owner` — owner_rep_id
5. `activity` — the deal's activity events
6. `aging` — the as-of date itself (pure passage of time: deal age, days in stage, days since activity,
   days to expected close all grow)
7. `context` — everything outside the deal that features read: the owning rep's trailing win rate, the
   account's prior wins / customer status, and any snapshot-level reference statistics. (Model A's frozen
   training statistics, e.g. segment median amount, are part of the model and do not change within C vs A.)

Evaluate `E(d)` under all 2^k combinations of {A-value, C-value} per group using model A, and compute exact
Shapley values φ_g. Σφ_g = E_C(d) − E_A(d) exactly (efficiency). Groups with no change get φ=0 and are
skipped (so most deals need few evaluations). Vectorize: batch all combinations of all deals into one
scoring call. Deal-level record: `{deal_id, case, delta, components: {group: φ}, primary_driver, before: {p_win, p_close_h, amount}, after: {...}}`.

Also split each deal's delta by *factor* (win probability vs timing vs amount) using the same Shapley
method over the three multiplicative factors — shown as a secondary view ("forecast fell because timing
got worse, not because the deal is less likely").

### 12.5 Model recalibration decomposition (B vs C)
Model components: `win, rep_calibration, timing, seasonality, amount_realization, payment_delay (collected only)`.
Exact Shapley over which components are swapped from A's version to B's version (≤ 2^6 = 64 analytic
evaluations over all deals — cheap). Each φ becomes a waterfall bar: "Win model retrained (v12→v13)", etc.

### 12.6 Range change
For P10/P90 (not additive), report: old/new P10, P90, width; change in concentration metrics; and the top
10 deals by change in variance contribution `Δ[amount² × P(win∧in window) × (1 − P(win∧in window))]`,
labeled "Range widened mainly because Deal X (₹4.2 Cr) moved into the window".

### 12.7 Output & reconciliation
`components` JSON is an ordered list for the waterfall:
```
[previous, window_roll, won_vs_expectation, won_outside_window, new_deals, reopened_added, lost_deals,
 removed, stage_moves, close_date_changes, amount_changes, owner_changes, activity, aging,
 model:win, model:rep_calibration, model:timing, model:seasonality, model:amount_realization,
 model:payment_delay, current]
```
Each: `{key, label, value_paise, deal_count, top_deals: [deal_id...]}`.
**Assert** `previous + Σ components == current` within 100 paise; otherwise fail the job loudly (never
publish an explanation that doesn't reconcile). Property-based tests (hypothesis) on random synthetic pairs.

### 12.8 Narrative
Deterministic templates (no LLM in v1). Rules:
- Headline: "Expected {target} revenue {rose/fell} {₹X} ({±y%}) to {₹Z} since {date of A}."
- Then the top 3 components by |value| with their top 1–2 deals named, e.g.
  "Mostly because Tata Steel – Platform (₹1.1 Cr) slipped its close date to January (−₹62 L) and three
  Enterprise deals went 3+ weeks without activity (−₹28 L)."
- Mention model recalibration only if |model total| > 10% of |ΔE|.
- Mention range change if width changed > 15%.
- All money via the lakh/crore formatter. Max ~70 words. Unit-tested with fixtures.
- v2 (optional, feature-flagged): LLM rewrite restricted to rephrasing; validate every number and deal
  name in the output appears in the structured input, else fall back to the template.

### 12.9 When explanations are computed
Automatically after every scheduled run versus the previous successful scheduled run, for all standard
targets and both metrics. On demand for any two runs via API (cached).

---

## 13. Accuracy tracking & backtesting (`engine/accuracy`)

- When a target window ends, compute actual booked/collected and fill `forecast_accuracy` for every run
  whose target has matured.
- Metrics by horizon and target type: MAPE, bias (mean signed % error), P10–P90 coverage (target ≈ 80%),
  CRPS (from stored histograms), and the same for the baseline → **"lift over baseline"**.
- **Backtest command:** `pipecast backtest --org X --from 2025-04-01 --to 2026-06-30 --every 7d` →
  reconstruct snapshot at each date, train models with cutoff = that date (or reuse weekly), run, and
  evaluate. Results shown on the Accuracy page and used in the sales pitch.
- Model monitoring: weekly PSI on key features, calibration drift (ECE on last 90 days of outcomes);
  alert admins if ECE > 0.08 or coverage outside 65–95%.

---

## 14. API (FastAPI, prefix `/api/v1`, all tenant-scoped)

Auth: `POST /auth/signup`, `/auth/login`, `/auth/logout`, `/auth/refresh`, `GET /auth/google/*`, `GET /me`
Org: `GET/PATCH /org`, `GET/POST/PATCH/DELETE /org/members`, `GET/PUT /org/settings`
Reference: `GET /segments`, `/teams`, `/reps`, `GET/PUT /stages` (default probabilities, mapping)
Imports: `GET /imports/template`, `POST /imports` (multipart), `GET /imports/{id}`, `POST /imports/{id}/confirm`, `GET /imports/{id}/errors.csv`
Deals: `GET /deals` (filters: status, stage, segment, rep, team, risk_flag, search; sort; cursor pagination),
`GET /deals/{id}` (with event timeline + latest forecast result + reason codes), `GET /deals/{id}/history`
Snapshots: `GET /snapshots`, `POST /snapshots`
Runs: `POST /forecast/runs` (→ 202 + run id), `GET /forecast/runs`, `GET /forecast/runs/{id}`,
`GET /forecast/runs/{id}/scenarios`, `/deals` (per-deal results, filters), `/concentration`, `/cash`
Latest: `GET /forecast/latest?target=h90&metric=booked`
Explain: `GET /forecast/explain?from={runId}&to={runId}&target=h90&metric=booked`,
`GET /forecast/runs/{id}/explanation` (vs previous)
Reps: `GET /reps/scorecards?team=`, `GET /reps/{id}/scorecard`
Models: `GET /models`, `GET /models/{id}` (metrics, reliability curve), `POST /models/train`, `POST /models/{id}/promote`
Accuracy: `GET /accuracy?target=h30`, `POST /backtests`, `GET /backtests/{id}`
Integrations: `GET /integrations`, `POST /integrations/{provider}/connect`, callback, `POST /integrations/{id}/sync`, `DELETE`
Jobs: `GET /jobs/{id}` (status polling; also SSE `GET /jobs/{id}/events` for live progress)

Conventions: errors `{error: {code, message, details}}`; money fields suffixed `_paise`; dates ISO 8601;
list endpoints return `{items, next_cursor}`.

---

## 15. Frontend (Next.js)

### 15.1 Design direction
Calm, data-dense, trustworthy — think Linear/Stripe dashboard quality, not a generic admin template.
- Neutral slate base, one accent (indigo), semantic colors: green up, red down, amber risk. Full dark mode.
- Typography: Inter (UI) + tabular numerals for all figures; JetBrains Mono for IDs.
- Every number formatted in lakh/crore with a tooltip showing exact ₹.
- Charts: ECharts with a shared theme file; always labelled axes; ranges shown as bands, not error bars.
- Motion: subtle (150–200ms), skeleton loaders, no spinners on full pages.
- Keyboard: `⌘K` command palette (jump to deal/rep/page), `g d` deals, `g f` forecast.

### 15.2 Pages
1. **Overview (`/`)** — hero range card per horizon (toggle 30/60/90, booked/collected): big Expected,
   a horizontal band showing Worst–Best with P50 tick, vs baseline and vs last run (▲▼ with ₹ delta).
   Below: the auto narrative ("What changed since Monday"), concentration gauge, top 5 risk deals,
   forecast trend line across recent runs with P10–P90 band.
2. **What changed (`/changes`)** — pick two runs (defaults: latest vs previous) + target + metric.
   Waterfall chart (clickable bars) → side panel listing deals in that bar with before/after p_win,
   timing, amount and their Shapley breakdown. Narrative at top. Range change card. "Model changes" section.
3. **Pipeline (`/deals`)** — TanStack Table: name, account, segment, rep, stage, amount, rep close date,
   model p_win vs stage prob (dual bar), P(close in 30/60/90), expected contribution, risk badges.
   Saved views. Deal detail drawer: event timeline, reason codes, close-date probability curve, cash timing.
4. **Forecast detail (`/forecast`)** — distribution histogram per target, fiscal month/quarter targets,
   by-segment and by-team breakdown, stress test result, baseline comparison.
5. **Reps (`/reps`)** — scorecard grid; optimism↔sandbagging scale with CI whiskers; per-rep page with
   commit history vs actual chart and the applied correction.
6. **Cash (`/cash`)** — booked vs collected by horizon, receivables aging, late-collection risk list,
   payment delay by segment.
7. **Accuracy (`/accuracy`)** — forecast vs actual over time, coverage, MAPE, lift over baseline, backtests.
8. **Models (`/models`, admin)** — versions, metrics, reliability diagrams, feature importance, promote.
9. **Data (`/data`)** — imports, integrations, data-quality checks (stale deals, missing close dates,
   deals without activity data), snapshot list.
10. **Settings** — org, fiscal year, currency, members/roles, stages & default probabilities, notifications.
11. **Onboarding** — sign up → create org → choose "Try with demo data" or "Import CSV" or "Connect CRM".

### 15.3 Notifications
Weekly digest (Monday 09:00 org time) via email (Resend or SES) and optional Slack webhook: headline range,
change vs last week with narrative, top 3 risk deals, link to `/changes`.

---

## 16. Synthetic data generator (`/synthetic`)

Purpose: realistic demo orgs, test fixtures, and **ground truth to validate the models**.

CLI: `python -m synthetic generate --org demo --start 2023-04-01 --end today --seed 42 --out data/demo/`
and `python -m synthetic advance --state data/demo/ --days 7` (continues the same world, emitting new events).
Output = the canonical CSVs (§5.1) + `truth.json` (hidden parameters).

### 16.1 World
- Company: "Acme Cloud India" (fictional). 4 segments. ~40 reps in 5 teams (North, South, West, Enterprise, Public Sector).
- ~6,000 historical deals over 3 years, ~600–900 open at any time; ~1,500 accounts.

| Segment | Deal size (lognormal median) | Median cycle (won) | Base win rate | Payment terms | Mean delay |
|---|---|---|---|---|---|
| SMB | ₹3 L | 35 d | 28% | 15 d | 5 d |
| MID | ₹15 L | 75 d | 24% | 30 d | 12 d |
| ENT | ₹80 L | 150 d | 20% | 45 d | 25 d |
| GOV | ₹1.2 Cr | 210 d | 18% | 60 d | 70 d (heavy tail, 8% > 180 d) |

- ~1% "whale" deals (₹5–25 Cr), mostly ENT/GOV.
- Stages: Prospecting (10%), Qualification (20%), Discovery/Demo (40%), Proposal (60%), Negotiation (80%),
  Contract Sent (90%), Closed Won, Closed Lost.

### 16.2 Hidden truths (written to `truth.json`)
- **Rep bias:** each rep has `optimism ∈ [−0.25, +0.30]` affecting rep_probability and forecast_category,
  and `date_optimism_days ∈ [0, 60]` (how early they set close dates). ~30% optimists, ~20% sandbaggers.
- **True win propensity** depends on segment, deal type (expansion > new), account is customer, rep skill,
  and decays with inactivity (hazard of silent death rises after 21 days of no activity).
- **Stage dynamics:** deals progress through stages with segment-dependent durations; 10% regress once.
- **Close-date pushes:** probability of push grows with deal size and rep date optimism.
- **Seasonality (fiscal months):** Apr 0.7, May 0.85, Jun 1.1 (Q1 end), Jul 0.9, Aug 0.95, Sep 1.15 (Q2 end),
  Oct 0.8, Nov 0.8 (Diwali), Dec 1.2 (Q3 end + calendar year-end), Jan 0.95, Feb 1.05, Mar 1.8 (FY end);
  plus a quarter-end surge in the last 10 days.
- **Amount realization:** won amount = amount × N(0.93, 0.07) (discounting).
- **Payments:** delays per segment as above, with 15% of accounts being chronic late payers (+30 d).
- **Macro shock:** one quarter with −20% win propensity across the board (tests the common factor).

### 16.3 Validation tests using truth
- Scorecard probability-bias ratio correlates with true optimism (Spearman ≥ 0.6) — primary check.
- Learned rep δ correlates negatively with true optimism (Spearman ≤ −0.4) — secondary check (the win
  model already uses rep_probability, so δ only carries the per-rep residual).
- Learned seasonality multipliers within ±0.2 of truth for ≥ 10 of 12 months, after **normalising the
  truth multipliers to mean 1** (the raw §16.2 values average ≈1.02).
- Segment delay means within ±20%.
- Win model AUC ≥ 0.75 on holdout; beats stage baseline on Brier.
- Backtest P10–P90 coverage between 70% and 90%.

---

## 17. Non-functional requirements
- Forecast run (snapshot + scoring + 10k sims + explanation) for 2,000 open deals: < 60 s end-to-end on a worker.
- API p95 < 300 ms for dashboard endpoints (precomputed results, no on-the-fly simulation).
- Reproducibility: same snapshot + model bundle + seed → byte-identical scenario results **within the same
  container image**, with BLAS/LightGBM/numexpr threads pinned (`OMP_NUM_THREADS=1` etc. in workers).
  Across images, results must agree within 1e-9 relative.
- Test coverage ≥ 85% on `app/engine`.
- Observability: structured JSON logs with `org_id`, `run_id`, `job_id`; Sentry for API, worker and web;
  job durations as metrics.
- Backups: daily Postgres backups, 30-day retention. Object storage versioning on.
- Data deletion: deleting an org hard-deletes all its rows and objects (async job) — required for trust.
  Uses `purge_organization()` (§4.4), the only permitted path for deleting `deal_events`.

## 18. Deployment
- Dev: Docker Compose. Prod v1: Render or Railway (API, worker, beat, Postgres, Redis) + Vercel (web) +
  Cloudflare R2 (object storage). Later: AWS (ECS Fargate, RDS, ElastiCache, S3) in ap-south-1 (Mumbai)
  for data residency.
- GitHub Actions: lint, typecheck, tests, build images, deploy to staging on `main`, prod on tag.
- Environments: `local`, `staging`, `production`; config via env vars validated by pydantic-settings.

## 19. Out of scope for v1 (keep interfaces open)
Revenue recognition schedules for subscriptions (ARR/MRR spreading), multi-currency FX conversion
(store currency, assume single currency per org in v1), SSO/SAML, SaaS billing for Pipecast itself,
mobile app, LLM chat over the pipeline.
