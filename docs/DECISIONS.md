# Decisions log

Format: `YYYY-MM-DD — Decision — Reason — Alternatives considered`

- 2026-09-29 — Expected case = simulation mean (P50 shown as secondary) — means are additive across deals, which makes exact change attribution possible — using P50 as expected.
- 2026-09-29 — HubSpot is the first CRM integration, then Zoho CRM, then Salesforce — free developer test accounts and good property-history API; Zoho for the Indian market — Salesforce first.
- 2026-09-29 — Money stored as integer paise — no floating-point rounding errors — numeric(18,2).
- 2026-09-29 — Own model registry table instead of MLflow — fewer moving parts for a small team — MLflow.
- 2026-09-29 — Deterministic narrative templates in v1, LLM rewrite optional later — explanations must be exactly correct and testable — LLM-generated narrative.
