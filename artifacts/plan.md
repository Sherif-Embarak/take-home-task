# Plan

Work step by step. Record each decision in [decisions.md](decisions.md) before moving on.

- [x] 0. Read brief, skim data, pick stack
- [x] 1. Project skeleton: Python env, dbt-duckdb, folder layout, .gitignore
- [x] 2. Data profiling: document every issue in data-findings.md
- [x] 3. Raw ingestion (Python): batch folder -> raw tables with batch metadata, idempotent
- [x] 4. Staging models: types, UTC timestamps, normalised statuses, dedupe
- [x] 5. Status history model (valid_from / valid_to)
- [x] 6. fct_orders (current state, finance type, first paid time)
- [ ] 7. Incrementality: batch 1 -> batch 2 correct; reload batch = no change
- [ ] 8. Tests (dbt + load-level checks), including a made-up fixture batch in `tests/fixtures/` that exercises L2/L3 (late event between known events; earlier `paid` arriving late), automated versions of the step-3 ingestion checks (D18), and reconciliation checks R1–R3 (D19)
- [ ] 9. Single load command (`make load BATCH=...`)
- [ ] 10. CSV exports of fct_orders and status history after batches 1+2
- [ ] 11. README: setup, run, assumptions (A1… from decisions.md), open questions for RockarTech, known gaps, production readiness, AI usage
