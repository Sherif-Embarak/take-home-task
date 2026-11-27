# RockarTech orders: first slice

Loads client batch extracts (orders, status history, attributes, customers) into a local DuckDB warehouse and builds:

- **`fct_orders`**: one row per order with its current state, finance type and first paid time;
- **`fct_order_status_history`**: one row per status an order was in, with `valid_from` and `valid_to`, so you can see what state any order was in on any past date.

Both are incremental: loading batch 1 then batch 2 gives the correct result, and reloading a batch changes nothing.

```
batch folder (4 CSVs) ──> raw (text, as in the file) ──> staging (types, UTC, row checks) ──> intermediate (dedupe, latest version)
   ingestion/load_batch.py         + load log                 views                            views
                                                                                                    │
                                    audit.data_audit <── what was held back / dropped / changed     ▼
                                                                         marts: fct_orders, fct_order_status_history (incremental)
```

Stack: Python (loader), dbt-core + dbt-duckdb (models and tests), DuckDB (a single local file, no server).

| Brief asks for | Where |
|---|---|
| Load the extracts into a local database | [ingestion/load_batch.py](ingestion/load_batch.py) → DuckDB |
| Orders with current state, finance type, first paid time | [models/marts/fct_orders.sql](models/marts/fct_orders.sql) |
| Status of any order on any past date | [models/marts/fct_order_status_history.sql](models/marts/fct_order_status_history.sql), query below |
| Incremental; reloading a batch changes nothing | both marts; checked by [scripts/regression_test.sh](scripts/regression_test.sh) |
| Tests before production | [Tests](#tests) |
| Assumptions, gaps, production notes, AI usage | the sections below |
| Outputs after batches 1+2 | [exports/](exports/) |
| One command for a new batch | `make load BATCH=<folder>` |

## Run it

Requires **Python 3.11+** and `make` (macOS/Linux). Run from the repo root.

```bash
make setup                          # create .venv, install pinned packages
make load BATCH=data/batch_1        # load a batch folder, then build and test all models
make load BATCH=data/batch_2
make load BATCH=<new batch folder>  # the one command for every new batch
```

- **Load batches in the order they were extracted.** Load 1 and 2 before a new batch.
- **The folder name is the batch id.** Loading a folder with the same name again is a reload of that batch: it replaces that batch's rows. A new batch needs a new folder name.
- **After changing the seed** (e.g. adding a new client), or after a reload that *removes* rows, run `.venv/bin/dbt build --profiles-dir . --full-refresh`. An incremental run only rebuilds orders with rows loaded since the last run.
- The warehouse is `warehouse/rockar.duckdb`, or `$DUCKDB_PATH` if it is set. Close any DBeaver connection to it first, because DuckDB allows only one writer.
- Without `make`: `.venv/bin/python -m ingestion.load_batch <folder>`, then `.venv/bin/dbt build --profiles-dir .`
- Other commands: `make export` rebuilds `exports/*.csv` (the state after batches 1+2) and `make test` runs all the tests.

**Look at the results** in DBeaver, or:

```bash
.venv/bin/python -c "import duckdb; duckdb.connect('warehouse/rockar.duckdb', read_only=True).sql(\"select * from audit.data_audit where batch_id = 'batch_3'\").show(max_rows=200)"
```

Status of every order at a point in time:

```sql
select * from marts.fct_order_status_history
where valid_from <= '2026-11-02 15:00+00' and (valid_to > '2026-11-02 15:00+00' or valid_to is null)
```

## What happens when a batch is loaded

| Outcome | When | Effect |
|---|---|---|
| **Batch rejected** | a file or contract column is missing, or a row has the wrong number of fields | nothing is written; the command exits with an error |
| **Row held back** | unknown client or status, unparseable timestamp/price/flag, negative price, empty key, unknown attribute; two versions of the same order, event or attribute that disagree within one batch | the rest of the batch loads; the record keeps its last good state; the row is listed in `audit.data_audit` |
| **Loaded, and noted** | exact duplicates dropped, status spelling normalised (`CANCELED` → `cancelled`), late event, soft delete, missing attribute | listed in `audit.data_audit` with the action taken |

`dbt build` then runs every test. An **error**-level failure makes the command exit non-zero. The data is still loaded, but check the failure before using the output. **Warnings** (e.g. an unknown finance type) are reported but don't fail the load.

## Key decisions and assumptions

- **Current state** comes from the latest order row by `updated_at`, never by load order. **Status times** (`first_paid_at`, history) come from status events by `event_time`, so a late event lands in the right place.
- **`first_paid_at`** is the earliest `paid` event. Repeat payments and paid → cancelled don't appear in the sample.
- **Timestamps are stored in UTC.** BRANDA values have no offset and are read as Europe/London. BRANDB offsets are used as written; RockarTech confirmed they are correct UTC+1 times. Offsets `Z`, `+01:00`, `+0100` and `+01` are accepted; any other ending (e.g. ` UTC`) is held back rather than guessed. The mapping is in `seeds/client_timezones.csv`, which also defines the known clients.
- **Attributes** (finance type, part exchange, deposit paid): each one takes its value from the latest batch that sent it, and no rows means unchanged (confirmed by RockarTech). If one batch sends two different values, both are held back, the earlier value is kept (null if none) and `has_attribute_conflict` is set. Row order in a file means nothing (RockarTech), so "last row wins" was rejected. Order 10007 therefore has `finance_type` null and the conflict flag set.
- **Statuses** are created, reserved, paid, delivered, cancelled. Anything else is held back.
- **Soft-deleted orders** are kept, with `is_deleted = true`.
- **Batch order** is when a batch was first loaded, so a later reload can't bring back old values. When two batches send different content for the same order version, event or attribute, the latest batch wins.

Three questions were emailed to RockarTech and answered: [artifacts/email-to-rockartech.md](artifacts/email-to-rockartech.md).

## Tests

- **Run by every `dbt build` (24 tests):**
  - unique and not-null keys;
  - accepted statuses;
  - history: one current row per order, no overlapping periods;
  - reconciliation:
    - raw rows match the load log;
    - every valid order and event reaches its mart;
    - every other row is in `data_audit` as held back;
    - the marts' counts and money match the intermediate views, so a bad incremental run is caught.
  - warning only: finance type in cash/hp/pcp, and order status agrees with the history.
- **`make test`:**
  - loader tests (pytest): rejection cases, reload, quoted values, non-UTF-8 file;
  - [scripts/regression_test.sh](scripts/regression_test.sh): loads batch 1, batch 2 and an [edge-case batch](tests/fixtures/README.md) (20 cases), then reloads each. After every step it checks that incremental = full rebuild, after every reload that nothing changed, and at the end that the result equals the hand-checked expected files.

Every dbt test was checked to fail on a deliberately broken warehouse.

## Known gaps

- **Hard deletes** in the source are not detected. An order deleted outright stays in `fct_orders`.
- **A removed attribute** can't be detected, because no rows means unchanged.
- **Extra columns** in a file are ignored without a warning.
- **Orphans** (an event for an order that never arrives) are kept but not listed in `data_audit`.
- **A cross-batch change with the same `updated_at`** is applied (latest batch wins) without an audit line.
- **Repeated identical statuses** (e.g. two `paid` events) become separate history rows.
- **Customers** are typed and checked in staging, but not modelled further: no SCD2 and no columns in the marts. Personal data stays out of the marts.
- **Batch order** relies on new batches being first loaded in extraction order. A different batch reusing an existing folder name would replace that batch; `raw._load_log` keeps each file's sha256, so this can be spotted.

## Before production

1. **A manifest with every batch** from the source: row counts, extract window and extract time. Reconcile against it, and take batch order from it rather than from load time. Our exports should carry the same kind of manifest.
2. **A versioned schema contract agreed with the source team:** columns, types, allowed values and what counts as a breaking change. Today it is the `COLUMNS` list in the loader. Generate both the loader check and the dbt source definitions from it.
3. **Scale:**
   - staging and intermediate are views that re-read all of raw on every run, and need to be incremental at volume;
   - the loader inserts row by row, and should use DuckDB `COPY` / `read_csv`.
4. **Orchestration and alerting:** schedule `make load`, and alert on test failures and on new held-back rows in `data_audit`.
5. **Hard deletes:** a periodic full list of order ids from the source, to compare against.
6. **Security:**
   - access control and encryption for the warehouse;
   - a retention and erasure policy for customer data;
   - hash-pinned dependencies;
   - escape CSV values that start with `=`, `+` or `@` if exports go to spreadsheet users.
7. **Customer history** if it's needed: a plain SCD2 model from raw, which already keeps every version. Not a dbt snapshot, which can't be rebuilt and misses versions between runs ([D25](artifacts/decisions.md)).
8. **Moving off DuckDB:** the models use some DuckDB syntax (`qualify`, `exclude`, `arg_max`), which needs small changes on another warehouse.

## How AI was used

I used Claude Code (Claude Opus, in VS Code) throughout: to summarise the brief, profile the data, draft code, tests and docs, and run checks. Three independent reviews were run in separate sessions; the last one ran the README on a clean copy and loaded made-up batches, which led to the fixes in [D30](artifacts/decisions.md). I made the decisions and pushed back where the AI was wrong:

- I found the "attributes arrive with the `created` event" pattern myself. The AI's first rule would have wiped attributes from 8 orders.
- BRANDB = Amsterdam was an unstated AI guess. I removed it, then re-added it once I found the `.nl` evidence and a test backed it.
- I cut the email questions from five to three, set the rule that all code must be plain and concise (the loader was cut from 148 lines to under 100), broadened the attribute conflict rule after RockarTech's reply, and asked for the edge-case batch and pytest.
- Two bugs were found by testing, not by reading: incremental ≠ full rebuild after a held-back conflict (D24), and a reload restoring an old attribute value (D26).

I checked results by hand in DBeaver against the raw CSVs: 10007's two finance types, 10015's late payment, 10016's soft delete, and the status counts.

Step-by-step log: [artifacts/ai-usage.md](artifacts/ai-usage.md).

## Repo layout and appendix

```
ingestion/load_batch.py   loader             models/staging, intermediate, marts, audit   dbt models
seeds/client_timezones    client → timezone  tests/   dbt tests, pytest, fixtures + expected results
scripts/                  regression, export exports/  CSVs after batches 1+2
```

Background (optional reading): [decisions](artifacts/decisions.md) (D1–D30) · [data findings](artifacts/data-findings.md) · [late-arriving cases](artifacts/late-arriving.md) · [logical data model](artifacts/logical-data-model.md) · [plan](artifacts/plan.md)
