# Decision log

Format: context, options, decision, why. Newest at the bottom.

## D1. Warehouse engine: DuckDB
- **Context:** The brief asks for "a database you can run locally". The client source systems are MySQL, but the warehouse is separate. Reviewers will run the load command on an unseen batch.
- **Options:** MySQL in Docker, Postgres in Docker, DuckDB.
- **Decision:** DuckDB (a single file database, installed with pip).
- **Why:** Reviewers need no Docker and no server, which lowers the risk of setup failing on their machine. `dbt-duckdb` is a well-maintained adapter, while `dbt-mysql` is community-run and has limited incremental/merge support.
- **Trade-off:** Less like a production warehouse. The SQL stays close to standard, so a move to Postgres/Snowflake/BigQuery is mostly a profile change.

## D2. Transformation: dbt
- **Why:** Gives tests, docs, lineage and incremental materialisations in one tool, all of which the brief asks about.

## D3. Ingestion: Python
- **Why:** A small script reads a batch folder into raw tables, adds batch metadata (`batch_id`, `source_file`, `loaded_at`) and stays idempotent per batch. It is also the entry point for the single load command.

## D4. Status history built from events, not dbt snapshots
- **Why:** Snapshots record when *we* loaded a row, not when the status changed. `order_status_history.event_time` holds the business time, so we build `valid_from` / `valid_to` from the events and check the result against `orders.status`.

## D5. Composite keys `(client_code, <id>)` everywhere
- **Why:** IDs collide across clients. For example, customer `1002` exists in both BRANDA and BRANDB.

## D6. Python environment: venv + pinned requirements.txt
- **Options:** venv + pip, uv.
- **Decision:** venv + `requirements.txt` with exact pins (dbt-core 1.12.7, dbt-duckdb 1.11.1, duckdb 2.0.1).
- **Why:** Every reviewer already has it, so there's no extra tool to install. Exact pins make reviewer runs reproducible.

## D7. Repo layout
- The dbt project sits at the repo root, and `profiles.yml` is in the repo so reviewers need no `~/.dbt` setup.
- The warehouse file is `warehouse/rockar.duckdb`. It's gitignored and can be overridden with the `DUCKDB_PATH` env var.
- The sample batches are unzipped into `data/batch_1`, `data/batch_2` and committed, so the CSV exports can be reproduced. The original zip is kept beside them in `data/`. The brief `.docx` is gitignored.
- Schemas: `raw` (written by Python), then `staging`, `intermediate` and `marts` (written by dbt). A `generate_schema_name` macro keeps those names clean, without dbt's default `main_` prefix.
- Inspecting the data: DBeaver. Its connection holds the DuckDB file lock, so disconnect it (or set it read-only) before running a load.

## D8. Conflicting finance_type (F7): last row wins + conflict flag + audit entry
- **Context:** BRANDA 10007 has two finance_type rows (`cash`, `hp`) in one batch, and no timestamp.
- **Options:** null + flag; last row wins; fail the load; last row wins + flag + audit (chosen).
- **Decision:** Take the value from the last row in the source file. Set `has_finance_type_conflict = true` and write the case to `data_audit`. Document it in the README and ask RockarTech.
- **Why:** Consumers always get a value, the guess is clearly marked, and the conflict can be traced.
- **Caveat:** Row order in a CSV extract has no meaning in the source DB. So ingestion must record each row's position in the file, so the choice can be reproduced. Even then, "last" is a convention, not the truth.

## D9. Soft deletes (F4): keep the order and flag it
- **Decision:** Soft-deleted orders stay in fct_orders with `is_deleted` and `deleted_at`. Consumers filter them out themselves.
- **Why:** The deletion stays traceable, and history and counts still reconcile with the source.

## D10. Timezones (F2): store UTC; BRANDA = Europe/London
- **Decision:** All timestamps become UTC `timestamptz`. Offsets in the data (BRANDB) are used as written. Values with no offset (BRANDA) are read as `Europe/London` local time.
- **Why:** A UK brand's MySQL most likely stores local time. In this sample it changes nothing for orders and events (all after the 25 Oct clock change), only for customer timestamps. To be confirmed with RockarTech.
- **Production note:** The timezone for each client should be configuration (a client → timezone mapping), not hard-coded.

## D11. Duplicates (F1): drop exact copies, fail on conflicts
- **Decision:** Identical copies of a row are collapsed to one in staging and logged in `data_audit`. If the same key arrives with *different* content in one batch, a test fails.
- **Why:** Exact copies are harmless noise from the extract. Conflicting versions are a source bug that must not pass silently.

## D12. `data_audit` table for warnings, errors and normalisations
- **Proposed by:** me (the candidate). Agreed.
- **Idea:** One table recording every data-quality event the pipeline handles: duplicates dropped, statuses normalised, conflicts resolved, soft deletes, late events, and so on. Columns roughly: `batch_id`, `check_name`, `severity` (info / warn / error), `source_table`, `client_code`, `record_key`, `detail`, `action_taken`, `detected_at`.
- **Why:** It records what was checked and decided, visible per batch, which is exactly what the brief asks about. It also lets the reviewers query what happened on their unseen batch.
- **Relationship to dbt tests:** dbt tests stay the gates (`error` severity stops the build). `data_audit` is the record of everything handled without stopping.
- **Design details:** to be settled in steps 3–4.

## D13. Order attributes are set once, at order creation (assumption A1)
- **Found by:** me (the candidate), checking order_status_history against order_attributes. AI checked it again with queries.
- **Evidence:** In both batches, the orders with attribute rows are exactly the orders whose `created` event is in that batch: 30/30 in batch 1, 2/2 in batch 2. None are missing and none are extra. Each order has 3 attributes (10007 has 4 because of its finance_type conflict, D8). The 8 orders that changed in batch 2 came with no attribute rows. That also explains why 10007's attributes appear only in batch 1, where it was created.
- **Assumption:** Attributes are written when an order is created and are not resent afterwards. A missing attribute row in a later batch means "unchanged", never "deleted".
- **Handling:** Upsert per `(client_code, order_id, attribute_code)`. This is correct under the assumption, and still safe if attributes do start arriving later (e.g. a finance type changed after creation).
- **Monitoring:** Two `data_audit` warnings: attributes arriving for an order created in an earlier batch, and a newly created order with no attributes or missing any of the three codes. Either would mean the assumption needs revisiting.
- **Limits:** Two batches is a small sample. The rule is inferred, not confirmed. Deleted attributes can't be detected. To be confirmed with RockarTech.

## D14. Status normalisation, business time, personal data (F3, F6, F10): approved defaults
- **F3:** Statuses are lowercased, and `canceled` / `cancelled` / `CANCELED` become `cancelled`. Accepted values: created, reserved, paid, delivered, cancelled. Anything else fails a test (error). Every change made by normalisation is logged to `data_audit`.
- **F6:** Business times (history `valid_from` / `valid_to`, `first_paid_at`) come from `event_time`. `inserted_at` / `updated_at` are only used to pick the latest version of a row and to detect late arrivals.
- **F10:** No personal data (email, first_name, postcode) in fct_orders. Only `customer_id`. Masking and access are covered in the README.

## D15. Customers as SCD2, with no point-in-time join in fct_orders (approved)
- **Question (from me):** Should customers be SCD2, and do we need a point-in-time join to the fact?
- **Proposal:** Yes to SCD2, no to the point-in-time join.
  - `dim_customers` is built from all raw customer versions: `valid_from = updated_at`, `valid_to = lead(updated_at)`, `is_current`. It's the same window pattern as the status history, so it can be rebuilt from raw and gives the same result if reloaded. dbt snapshots are not used (same reasoning as D4).
  - Worth it mainly for `marketing_opt_in`. Consent history matters under GDPR/PECR, and Y→N changes already appear in batch 2.
  - fct_orders holds only `customer_id`, with no customer attributes (D14/F10), so **no point-in-time join is needed**. If a consumer needs "the customer as at order time", the join is `customer_id` + `created_at between valid_from and valid_to`. Documented, not built.
- **Limit:** We only see one version per batch. Changes between two extracts are collapsed into one.

## D16. Late-arriving data (approved). Detail in late-arriving.md
- Incremental processing never uses `event_time` as a watermark (it would drop 90070, L1).
- Raw is append-only and keyed by `batch_id`. Reloading a batch deletes and re-inserts that batch's rows.
- Staging dedupes on natural keys (`event_id`; `(client_code, order_id)` latest by `updated_at`).
- History and `first_paid_at` are recomputed for every order touched by the batch, so late events can be inserted between known events (L2, L3).
- History rows carry `batch_id` / `inserted_at`, so "what we knew then" can be reconstructed (L4).
- Late events, orphans and early-arriving facts are logged to `data_audit`.
