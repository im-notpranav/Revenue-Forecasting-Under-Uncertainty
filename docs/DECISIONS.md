# Decisions log

Format: `YYYY-MM-DD — Decision — Reason — Alternatives considered`

- 2026-09-29 — Expected case = simulation mean (P50 shown as secondary) — means are additive across deals, which makes exact change attribution possible — using P50 as expected.
- 2026-09-29 — HubSpot is the first CRM integration, then Zoho CRM, then Salesforce — free developer test accounts and good property-history API; Zoho for the Indian market — Salesforce first.
- 2026-09-29 — Money stored as integer paise — no floating-point rounding errors — numeric(18,2).
- 2026-09-29 — Own model registry table instead of MLflow — fewer moving parts for a small team — MLflow.
- 2026-09-29 — Deterministic narrative templates in v1, LLM rewrite optional later — explanations must be exactly correct and testable — LLM-generated narrative.
- 2026-09-29 — Spec review fixes adopted (review by Claude Code, approved by owner):
  1. Shapley players are raw-input groups with features recomputed per combination; added a 7th `context` group (rep trailing win rate, account history, snapshot reference stats) — guarantees exact reconciliation.
  2. `days_to_expected_close` is split automatically between `close_date` and `aging` because it is derived from raw inputs, not a player itself.
  3. Window roll is unconditional (A's data only); all deal-level comparisons start from `E_A'`; rolling-target wins are always "won outside window".
  4. Timing model uses right-censoring for open and lost deals; win model uses a per-segment cohort cutoff (P90 cycle length).
  5. `org_id` added to `forecast_receivable_results` and `forecast_concentration`; RLS uses `current_setting(..., true)`; `memberships` has a user-scoped policy.
  6. `deal_events` deletion allowed only via `purge_organization()` for org deletion.
  7. Seasonality shrinkage weight n/(n+0.5); truth normalised to mean 1 before comparison.
  8. Win / isotonic / rep-offset fitted on three consecutive time blocks; primary rep check uses scorecard bias ratio.
- 2026-09-29 — Fiscal years named by the calendar year they end in (FY27 = Apr 2026–Mar 2027; Jan-start FY26 = Jan–Dec 2026).
- 2026-09-29 — Baseline forecast counts overdue open deals in every horizon — mirrors naive CRM behaviour, which is what we benchmark against.
- 2026-09-29 — Byte-identical reproducibility guaranteed within one container image with threads pinned; 1e-9 relative across images.
- 2026-09-29 — Google OAuth behind a feature flag; staging deploy config written but not executed until accounts exist — so Phase 0 is not blocked on external accounts.
- 2026-09-29 — Leftover spec inconsistencies resolved without editing SPEC.md: (a) §7 "Split" is superseded by the §9.2 three-block split over the §6.1 cohort (win model on the oldest block, isotonic on the middle, rep offsets on the newest); (b) §12.4 efficiency reads `Σφ_g = E_C(d) − E_A'(d)` — every Shapley combination is evaluated on B's absolute window, so the all-A combination equals `E_A'(d)`; (c) §12.3's "Won before window" is the same component as "Won outside window", which is the name used everywhere — simplest reading consistent with the rest of the spec — editing SPEC.md text.
- 2026-09-29 — P0.1 local mode is Docker Compose (`make up`). Verified in the Claude Code cloud container: the Docker daemon runs once started with `dockerd`, pulls images and maps ports; `make up-native` is not needed — Docker works — native-binaries fallback.
- 2026-09-29 — MinIO images come from `quay.io/minio/*` (owner chose to keep MinIO and allow quay.io) — MinIO no longer publishes `minio/minio` / `minio/mc` on Docker Hub — another S3-compatible server from Docker Hub.
- 2026-09-29 — The backend image installs uv from PyPI instead of copying it from `ghcr.io/astral-sh/uv` — ghcr.io blob downloads are blocked in the cloud dev container, PyPI works everywhere — ghcr.io image copy.
