# Plan

Work step by step. Record each decision in [decisions.md](decisions.md) before moving on.

- [x] 0. Read brief, skim data, pick stack
- [x] 1. Project skeleton: Python env, dbt-duckdb, folder layout, .gitignore
- [x] 2. Data profiling: document every issue in data-findings.md
- [x] 3. Raw ingestion (Python): batch folder -> raw tables with batch metadata, idempotent
- [x] 4. Staging models: types, UTC timestamps, normalised statuses, dedupe
- [x] 5. Status history model (valid_from / valid_to)
- [x] 6. fct_orders (current state, finance type, first paid time)
- [x] 7. Incrementality: batch 1 -> batch 2 correct; reload batch = no change (`scripts/regression_test.sh`, edge-case batch in `tests/fixtures/`, D26)
- [x] 8. Tests (dbt + load-level checks), including L2/L3 cases in the fixture batch (late event between known events; earlier `paid` arriving late), automated versions of the step-3 ingestion checks (D18), and reconciliation checks R1–R3 (D19)
- [ ] 9. Single load command (`make load BATCH=...`)
- [ ] 10. CSV exports of fct_orders and status history after batches 1+2
- [ ] 11. README, **short (1–2 pages)**, with `artifacts/` linked as an appendix:
  1. What this is (one paragraph) + model diagram (raw → staging → intermediate → marts)
  2. Setup and the single load command
  3. What happens on a new batch (rejected vs held back vs loaded; `data_audit`)
  4. Key assumptions (A1–A5) and open questions (email)
  5. Tests and known gaps
  6. Before production (manifest/control totals, incremental staging at volume, hard deletes, customers SCD2, monitoring)
  7. How AI was used (summary; detail in artifacts/ai-usage.md)
