# Plan

Work step by step. Record each decision in [decisions.md](decisions.md) before moving on.

- [x] 0. Read brief, skim data, pick stack
- [x] 1. Project skeleton: Python env, dbt-duckdb, folder layout, .gitignore
- [x] 2. Data profiling: document every issue in data-findings.md
- [ ] 3. Raw ingestion (Python): batch folder -> raw tables with batch metadata, idempotent
- [ ] 4. Staging models: types, UTC timestamps, normalised statuses, dedupe
- [ ] 5. Status history model (valid_from / valid_to)
- [ ] 6. fct_orders (current state, finance type, first paid time)
- [ ] 7. Incrementality: batch 1 -> batch 2 correct; reload batch = no change
- [ ] 8. Tests (dbt + load-level checks)
- [ ] 9. Single load command (`make load BATCH=...`)
- [ ] 10. CSV exports of fct_orders and status history after batches 1+2
- [ ] 11. README: setup, run, assumptions (A1… from decisions.md), known gaps, production readiness, AI usage
