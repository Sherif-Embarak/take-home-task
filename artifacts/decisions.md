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

## D8. Conflicting attribute values (F7): hold back, keep the earlier value, flag (revised after RockarTech's reply, see D26)
- **Context:** BRANDA 10007 has two finance_type rows (`cash`, `hp`) in one batch, and no timestamp.
- **RockarTech's answer:** an order should have only one finance type, so this is a data quality issue. **Row order in the extract is not guaranteed**, so "later in the file" doesn't mean "more recent". How to show the value is our choice.
- **Decision:** the same rule as conflicting orders and events (D11), for **every** attribute, not only finance_type. If one batch sends different values for the same order and attribute, all those rows are held back and the attribute keeps its value from an earlier batch, or null if there is none. `has_attribute_conflict = true` (replaces `has_finance_type_conflict`), and a line goes to `data_audit`.
- **Result:** 10007 now has `finance_type = null` with the flag set (previously `hp`, the last row in the file).
- **~~Last row in the file wins~~** was rejected after the reply: row order means nothing, so the pick was arbitrary.

## D9. Soft deletes (F4): keep the order and flag it
- **Decision:** Soft-deleted orders stay in fct_orders with `is_deleted` and `deleted_at`. Consumers filter them out themselves.
- **Why:** The deletion stays traceable, and history and counts still reconcile with the source.

## D10. Timezones (F2): store UTC; BRANDA = Europe/London
- **Decision:** All timestamps become UTC `timestamptz`. Offsets in the data (BRANDB) are used as written. Values with no offset (BRANDA) are read as `Europe/London` local time.
- **Why:** A UK brand's MySQL most likely stores local time. In this sample it changes nothing for orders and events (all after the 25 Oct clock change), only for customer timestamps. To be confirmed with RockarTech.
- **Production note:** The timezone for each client is configuration (the `client_timezones` seed), not hard-coded.
- **BRANDB:** the seed says `Europe/Amsterdam`. The evidence: all 12 customers have `.nl` emails and Dutch postcodes (`1011 AB` format), and every order is in EUR. It is only used if a value arrives **without** an offset (none do). Values with an offset are **trusted as written**.
  - *History:* first added as an unstated guess, then removed after my pushback. Re-added once I saw the `.nl` evidence, now with the evidence written down.
- **BRANDB's fixed `+01:00` (checked against both zones, see F2a):** 10 summer values all show `+01:00`, but Amsterdam would give +02:00. 72 winter values all show `+01:00`, but London would give +00:00. **Neither real zone fits.** A fixed `+01:00` fits all 82, which points to a hard-coded offset in the source or extract. My idea that the values had been converted to London time was ruled out by the winter values.
  - *Impact:* all 10 summer values are `customers.updated_at`. No order or event falls in summer, so fct_orders and history are unaffected either way. Asked in the email.

## D11. Duplicates (F1): drop exact copies, hold back conflicts (revised after review, see D17)
- **Decision:** Identical copies of a row are collapsed to one in the intermediate models and listed in `data_audit`. If the same key arrives with *different* content in one batch, those rows are **held back**: listed in `data_audit`, the record keeps its last good state, and the rest of the batch loads. Different content in *different* batches: the latest batch wins (D30).
- **Why:** Exact copies are harmless noise from the extract. Conflicting versions are a source bug that must not pass silently, but it shouldn't stop every other order from loading.
- **Original version:** a test failing and stopping the build. Changed after the independent review pointed out that a hard stop on the reviewers' batch means no output at all.

## D12. `data_audit`: one minimal model (revised after the second review)
- **Proposed by:** me (the candidate). Narrowed down after the second independent review warned against turning it into a framework.
- **What:** one dbt model, `audit.data_audit` (own folder and schema: it reports on the pipeline, it is not a business mart), rebuilt every run from staging. A plain `union` of a few selects (not `union all`, so a duplicated source row gives one line), one per kind of issue. Columns: `batch_id`, `source_table`, `client_code`, `record_key`, `issue`, `action`.
- **What it lists:** rows held back because of an `_issue` (D17); held-back conflicts (same key with different content, D11); exact duplicate rows dropped (F1); attribute conflicts (D8); orders missing an attribute (D13 monitoring); statuses changed by normalisation (D14); late events (D16); soft deletes (D9).
- **Not in it:** severity levels, timestamps of detection, Python. Severity lives in the dbt tests (warn vs error). `data_audit` is only the list of what was handled and how.
- **Why:** it answers "what did the pipeline do with our batch?" with one query: `select * from audit.data_audit where batch_id = 'batch_3'`.

## D13. Order attributes: rarely change, changes come in the next batch (assumption A1, confirmed by RockarTech)
- **Found by:** me (the candidate), checking order_status_history against order_attributes. AI checked it again with queries.
- **Evidence:** in both batches, the orders with attribute rows are exactly the orders whose `created` event is in that batch (30/30 in batch 1, 2/2 in batch 2). The 8 orders that changed in batch 2 came with no attribute rows.
- **RockarTech's answer:** attributes can change after creation, but rarely. Changed rows come in the next batch. An order with no attribute rows in a batch means nothing changed.
- **Handling:** upsert per `(client_code, order_id, attribute_code)`: each attribute takes its value from the latest batch that sent it. "Latest batch" = the batch first loaded most recently, so a reload can't bring an old value back (D26).
- **Checks:** staging holds back unknown attribute codes and yes/no attributes with any other value. `data_audit` lists any order that never received one of its three attributes.
- **Known gap:** RockarTech didn't say whether an attribute can be removed. A removed attribute can't be detected, because no rows means "no change".

## D14. Status normalisation, business time, personal data (F3, F6, F10): approved defaults
- **F3:** Statuses are lowercased, and `canceled` / `cancelled` / `CANCELED` become `cancelled`. Accepted values: created, reserved, paid, delivered, cancelled. Anything else is held back in staging (D17), and the marts' `accepted_values` test is a second guard. Every change made by normalisation is logged to `data_audit`.
- **F6:** Business times (history `valid_from` / `valid_to`, `first_paid_at`) come from `event_time`. `inserted_at` / `updated_at` are only used to pick the latest version of a row and to detect late arrivals.
- **F10:** No personal data (email, first_name, postcode) in fct_orders. Only `customer_id`. Masking and access are covered in the README.

## D15. Customers: not modelled beyond staging (revised after the second review)
- **Question (from me):** Should customers be SCD2, and do we need a point-in-time join to the fact?
- **First answer:** build `dim_customers` as SCD2 for consent history (`marketing_opt_in` changes Y→N in batch 2).
- **Revised:** **not built.** The brief never asks for customers, and fct_orders only needs `customer_id` (F10). Building SCD2 anyway would be gold-plating a "first slice". Pointed out by the second independent review, and I agreed.
- **What remains:** `stg_customers` (typed, UTC) exists. The README notes how it would be done: SCD2 built from all raw versions (`valid_from = updated_at`, `valid_to = lead(updated_at)`), joined to an order with `customer_id` + `created_at between valid_from and valid_to`.

## D16. Late-arriving data (approved). Detail in late-arriving.md
- Incremental processing never uses `event_time` as a watermark (it would drop 90070, L1).
- Raw is append-only and keyed by `batch_id`. Reloading a batch deletes and re-inserts that batch's rows.
- The intermediate models dedupe on natural keys (`event_id`; `(client_code, order_id)` latest by `updated_at`).
- History and `first_paid_at` are recomputed for every order touched by the batch, so late events can be inserted between known events (L2, L3).
- History rows carry `batch_id` / `inserted_at`, so "what we knew then" can be reconstructed (L4).
- Late events are listed in `data_audit`. Orphans (an event or order with no matching order or customer) are not checked: none in the sample, a known gap (late-arriving.md L7, L8).

## D17. Failure policy: hold back bad rows, stop on bad batches
- **Context:** The independent review (see ai-usage.md) pointed out a conflict. "Fail loud" stops the load, but the reviewers will run our command on an unseen batch and expect output.
- **Decision:**
  - **Row-level problems: hold back the row, log it, keep loading.** Examples: same key with different content (D11), a `client_code` with no timezone mapping (D10), an unparseable timestamp or number, an unknown status (D14). The rows are listed in `data_audit`, and the affected record keeps its last good state.
  - **Batch-level problems: stop the load.** Examples: a missing file, missing or renamed columns, an unreadable CSV. Nothing in that batch is written.
  - Tests on the integrity of the models built (unique keys, history without overlaps, reconciliation) are **error** level. Held-back rows are not a test failure; they are listed in `data_audit`.
- **Why:** Bad rows can't corrupt good data, every problem is visible in one place, and a single odd row can't block the whole batch.
- **Timezones:** each client's timezone comes from a seed, `client_timezones` (BRANDA → Europe/London, BRANDB → Europe/Amsterdam, see D10). A client missing from the seed is held back as `unknown client_code`. A value with no offset for a client with no timezone is held back as `bad timestamp`. Nothing is ever given a guessed timezone.

## Open questions for RockarTech, and assumptions (reviewed with me)
**Email (the answer would change the output):**
Sent, and answered on 2026-11-26 (reply in [email-to-rockartech.md](email-to-rockartech.md)):
1. Order 10007's two finance types → a data quality issue; row order isn't guaranteed. Handling revised (D8).
2. BRANDB `+01:00` → trust the offsets as written. No change (A3).
3. Attributes after creation → they can change, rarely, in the next batch; no rows means no change. Handling holds; bug found and fixed (D13, D26).

**Assumptions for the README (not asked, because a reasonable default exists or there is no evidence either way):**
- **A2. Statuses:** created, reserved, paid, delivered, cancelled is the complete list. Anything else is held back as a safety net (D14, D17).
- **A3. Timestamps are trusted as written.** BRANDA has no offset and is read as Europe/London. BRANDB sends an explicit offset, used as is (Europe/Amsterdam is the fallback, never used in the sample). RockarTech confirmed BRANDB's `+01:00` offsets are correct UTC+1 times.
- **A4. `first_paid_at`** = the earliest `paid` event. In the sample every order has at most one `paid` event and none goes paid → cancelled, so repeated payments are untested.
- **A5. The extract selects by write time,** with a separate cut-off per client (inferred, D16). The design doesn't depend on it: an overlap gives duplicates that are dropped, a late row is merged in by key, and a reload replaces that batch.
- **Known gap: hard deletes.** An order deleted outright in the source never appears in a batch and would stay in `fct_orders`. The source uses soft deletes (`deleted_at`), so this is noted, not asked.

## D18. Raw ingestion design (step 3)
- **Command:** `python -m ingestion.load_batch <batch_folder> [--db path]`. Wrapped by `make load` (D28).
- **`batch_id` = the folder name** (e.g. `batch_1`). Loading the same folder again counts as a reload of that batch. Risk: a *different* folder with the same name would replace that batch. `raw._load_log` keeps a fingerprint (sha256) of every file loaded, so it can be spotted.
- **Raw tables** `raw.orders`, `raw.order_status_history`, `raw.order_attributes`, `raw.customers`: contract columns only, **all as text and exactly as in the file** (empty stays `''`). Plus `_source_row_number` (line in the file, needed for D8), `_batch_id`, `_source_file`, `_loaded_at`.
- **Idempotent:** one transaction per batch deletes the batch's raw rows and inserts them again. A failure before the commit writes nothing.
- **Batch-level checks (D17), which reject the whole batch with exit code 1 and write nothing:** missing file, missing contract column, a row with the wrong number of fields.
- **Extra columns** are ignored. This is a known gap: they are not reported (noted for the README).
- **Parsing:** Python's `csv` module with `newline=""`, so `\r\n` endings and quoted commas or line breaks are handled. Row-by-row inserts are fine at this size. At production volume this would be DuckDB `COPY` / `read_csv`.
- **Kept simple on purpose** (straightforward, concise code). No custom exception classes, no special lock handling (DuckDB's own error already names the process holding the lock), and no reload-diff reporting.
- **Tested by hand (to become automated tests in step 8):** load 1 → 2 → reload 1 gives the same row counts. Missing file, missing column and ragged row are rejected with nothing written. An extra column is ignored. A quoted comma and line break are kept intact.

## D19. Reconciliation checks (built in step 8 as dbt tests)
- **Why:** Show the batch was loaded completely and correctly, not just that the models run. Implemented as plain dbt tests, with no extra framework.
- **R1. Rows in = rows out (error):**
  - File → raw: for every batch, `raw._load_log.row_count` equals the rows in the raw table.
  - Raw → fct: distinct `(client_code, order_id)` in raw = rows in `fct_orders` + orders held back (D17). With the duplicates dropped, every raw row is accounted for in `data_audit`.
- **R2. One source against another (warn + `data_audit`):**
  - `orders.status` = the latest event status in the history.
  - `orders.created_at` = the time of the `created` event.
  - Every paid or delivered order has a `first_paid_at`.
- **R3. Money totals (error):** `sum(total_price)` and order count per client and currency match between `int_orders` and `fct_orders`, and the event counts between `int_order_events` and the history. The intermediate views are recomputed from all of raw on every run, so this checks the incremental marts on every production run. (Revised in step 8: comparing with raw itself would have re-implemented `int_orders` inside a test.)
- **Not possible yet (README, production):** reconciling against the source system itself. Ask RockarTech for a manifest in each batch (row counts per file, extract window) so R1 can start from the source's own numbers.

## D20. Staging models are views
- **Options:** views, rebuilt from all raw rows on every query; incremental tables.
- **Decision:** views.
- **Why:** At this data size they're simple and always correct. Reloading a batch changes raw, and staging follows automatically. The incremental work (D16) belongs in the history and `fct_orders` models.
- **Production note:** at volume, staging would become incremental (or the raw tables would be partitioned by batch).

## D21. Staging design (step 4)
- **One view per raw table** (`stg_orders`, `stg_order_status_history`, `stg_order_attributes`, `stg_customers`). Each is **1:1 with raw**: no dedupe and no filtering. Dedupe, latest version and conflicts are handled in the next layer.
- **Typing:** timestamps go through the `to_utc` macro. An explicit offset (`Z`, `+01:00`, `+0100`, `+01`) is used as written. A value ending in a time with no offset is read as local time in the client's timezone from the `client_timezones` seed. Anything else (e.g. ` UTC`, a date only) becomes null and is held back (D30). `try_cast`, so a bad value becomes null instead of failing the build. Prices become `decimal(12,2)`, and `marketing_opt_in` Y/N becomes a boolean.
- **IDs stay text.** They are only used as keys, and casting them could fail on a new client's format.
- **Statuses:** the `normalise_status` macro (lowercase, cancel spellings → `cancelled`). `status_raw` keeps the original for the audit.
- **Unknown client** is checked by whether the client is in the seed (`is_known_client`), not by whether it has a timezone.
- **`_issue` column:** null when the row is fine, otherwise the first problem found: `unknown client_code`, `unknown status`, `bad timestamp`, `bad deleted_at`, `bad total_price` (also negative), `bad marketing_opt_in`, `empty value`, `empty required value`, `unknown attribute_code`, `bad yes/no value`. Rows with an `_issue` are held back downstream and reported in `data_audit` (D17).
- **Session timezone UTC** (profiles.yml), so timestamps always display in UTC.
- **Tested by hand:** batches 1+2 give 0 issues. BRANDA summer customer times shift −1h and winter times don't. BRANDB `+01:00` shifts −1h. All cancel spellings map to `cancelled`. A test batch with five bad orders gets the right `_issue` on each one.

## D22. Status history: incremental model built from events (step 5)
- **Models:** `int_order_events` (view) keeps valid events only, one row per `(client_code, event_id)`. Exact copies are dropped, and an event_id with conflicting content is held back. `fct_order_status_history` (incremental) has one row per status, with `valid_from` = event_time, `valid_to` = the next event's time, and `is_current`.
- **Incremental (option A, chosen):** `delete+insert` on `(client_code, order_id)`. Each run finds the orders with events loaded since the last run (`_loaded_at` > the max in the table) and rebuilds them from **all** their events. A late event can land anywhere in the timeline, and reloading a batch recomputes the same orders with the same result.
- **Ordering:** by `event_time`, then `inserted_at`, then `event_id` to break ties.
- **Intermediate models are views** (changed from table). They're cheap at this size, and it keeps one fewer copy of the data.
- **Tested by hand (to automate in steps 7–8):** batch 1 → batch 2 incrementally gives the same result as a full refresh, and reloading batch 1 changes nothing (79 rows = 81 raw − 2 duplicates; 32 orders, one current row each). 10015's late payment 90070 closes `reserved` at 14:59:00 (L1). A made-up late event between two known events is placed correctly, and the incremental result still equals a full refresh (L2).
- **Known behaviour:** two consecutive events with the same status (e.g. reserved → reserved) stay as two rows. It's an event log, and nothing is merged. Not seen in real data.

## D23. fct_orders (step 6)
- **Current state from the order row (option A, chosen).** It's the source's own statement of current status, and it carries the soft delete. Status times come from events. A mismatch between the order row and the history becomes reconciliation check R2.
- **`int_orders` (view):** the latest valid version per order, by `updated_at` (then the latest batch, D26/D30, then row number). It's never "last loaded", so reloading an old batch can't overwrite newer data (L6). If one batch sends the same `(order, updated_at)` with different content, those copies are held back and the order falls back to its latest version that is not in conflict (D11). Neither conflicting copy can be trusted.
- **`int_order_attributes` (view):** pivots the attributes into columns. Each attribute keeps its value from the latest batch that sent it, which is the upsert per attribute from D13. Conflicts are held back and flagged with `has_attribute_conflict` (D8, revised; batch order D26). `part_exchange` and `deposit_paid` are included as booleans, since it costs nothing extra.
- **`first_paid_at`** = the earliest `paid` event_time, taken from `int_order_events` directly, not from the history mart, so the two incremental models don't depend on each other.
- **Incremental:** `delete+insert` on `(client_code, order_id)`. An order is rebuilt when any of its source rows (order, attribute or event, **valid or held back**) were loaded since the last run. This is taken from staging, not from the intermediate models. See the bug fix in D24.
- **Tested by hand:** batch 1 → 2 incrementally = full refresh, and reloading batch 1 or batch 2 = no change (both marts). 32 orders, all with a finance_type. 15 paid/delivered orders, all with `first_paid_at`. 10007 = `hp` + conflict flag (now null, D8 revised). 10015 first paid at 14:59:00 (late event). 10016 `is_deleted`. Current-status counts equal the history's current rows (3/5/2/13/9). A conflicting version of 10002 was held back (price unchanged), and a newer version of 10003 was applied.

## D24. Bug fix: decide which orders to rebuild from staging, not from the cleaned models
- **Found while testing `data_audit`** with a made-up batch where order 10002 arrives with the same `updated_at` as batch 2 but a different price.
- **Bug:** both marts picked the orders to rebuild from the *cleaned* intermediate models. A held-back conflict removes rows from those models, so the order didn't look new and wasn't rebuilt. It kept its old values, while a full refresh gave a different answer (incremental ≠ full refresh). Conflicting events affected the history model in the same way.
- **Fix:** a small model, `int_order_loads`, gives the latest `_loaded_at` of **any** staging row for the order, valid or held back. Both marts read it, so the marts read only intermediate models (staging is read only by intermediate and by `audit.data_audit`, whose job is to report what intermediate drops). An order is rebuilt when that is newer than the table's watermark, and the value is stored as the new watermark.
- **Regression test (by hand, to automate in step 7):** batch 1, batch 2, reload 1, reload 2, the conflict batch, the late-event batch and the bad-rows batch, one after another. After each, the incremental result equals a full refresh for both marts, and the reloads equal the state before them.
- **Also changed:** `data_audit`'s "no finance_type" check now comes from `int_orders`, so it carries a `batch_id`.

## D25. Customer history (SCD2): not built
- **Evidence:** 2 of 26 customers change across batches 1 and 2 (BRANDA 1004, BRANDB 1002). Both changes are `marketing_opt_in` going from true to false. Every order has a matching customer.
- **Decision:** don't build customer SCD2. The brief asks for no customer columns, and for marketing consent the current value is the one that matters. SCD2 would also multiply copies of personal data and make GDPR erasure harder. Extends D15.
- **If it were needed:** a plain model over `stg_customers`, using the same pattern as `fct_order_status_history`: `valid_from = updated_at`, `valid_to = lead(updated_at)`. It can be fully rebuilt, places a late version correctly, and our regression covers it. Orders would join on `created_at` between `valid_from` and `valid_to`.
- **Why not a dbt snapshot:**
  1. it is stored state that can't be rebuilt: a dropped table loses the history, and there is no full refresh to compare against;
  2. it depends on run order: two batches loaded before one snapshot run lose the version in between;
  3. its timestamp strategy ignores an older version that arrives late.
  A snapshot suits sources that overwrite rows in place. Ours keeps every version in raw.

## D26. Batch order = first load time, not last load time (bug fix after RockarTech's reply)
- **Found while checking the reply:** attributes do change (D13), so I tested a change followed by a reload. Batch 3 changed 10001's finance_type from `pcp` to `cash`; reloading batch 1 then brought `pcp` back. A reload must change nothing.
- **Cause:** the latest attribute value was picked by `_loaded_at`. A reloaded batch gets a new `_loaded_at`, so an old batch looked newest. The sample has no attribute changes, so the regression didn't catch it.
- **Fix:** a staging view, `stg_batches`, gives each batch's **first** load time from `raw._load_log`. Attributes are ordered by it. `int_orders` and `int_order_events` use it too, to choose between copies from different batches (the latest batch wins, D30), so `_batch_id` in the history can't flip after a reload. `_loaded_at` is still the incremental watermark: a reload must trigger a rebuild.
- **Assumption:** new batches are loaded for the first time in the order they were extracted. A batch has no extract time of its own; working one out from row timestamps fails for a batch with only attribute rows.
- **Why not batch folder names:** as text `batch_10` sorts before `batch_2`, and the reviewers' batch name is unknown. Relying on names would mean rejecting a batch whose folder isn't named `batch_<n>`. In production the extract should come with a manifest giving its extract time, and the order would come from that (README production note).
- **Why not just a README note:** the brief requires that reloading a batch changes nothing, and RockarTech confirmed attributes do change, so without this fix a reload could bring back an old value.
- **Tested:** `scripts/regression_test.sh` loads batch 1, batch 2 and the edge-case batch (`tests/fixtures/batch_3_edge_cases/`), then reloads each. Every step: incremental = full refresh; every reload: nothing changes; final state = `tests/fixtures/expected/`.

## D27. Tests (step 8)
- **dbt tests, run by every `dbt build`:**
  - keys: `unique_combination` (a 5-line generic test in `tests/generic/`, so no dbt_utils package to install) on `(client_code, order_id)` and `(client_code, event_id)`, plus `not_null` on keys and required columns;
  - statuses: `accepted_values` on both marts, from the same `accepted_statuses` var that staging uses (one list, D14);
  - `finance_type` in cash/hp/pcp: **warn**, as the full list isn't known;
  - history: one current row per order, no overlapping periods;
  - reconciliation R1 (raw rows = load log; every valid order/event reaches its mart; everything else is in `data_audit` as held back), R2 (**warn**: orders agree with the history), R3 (marts = intermediate).
- **Checked that they can fail:** in a copy of the test warehouse I broke a price, duplicated an order, deleted an order, set two current rows, opened a period, used an unknown status and deleted a raw row. Every break was caught. The first R1 version missed the deleted order (it accepted any "held back" audit line for that order), so it was rewritten.
- **Loader tests:** `tests/test_load_batch.py`, run with pytest (switched from `unittest` at my request: shorter tests, quieter output, the industry default; one more pinned package): reload gives the same rows; missing file, missing column and wrong field count reject the batch and write nothing; an extra column is ignored; a quoted comma and line break are kept.
- **Regression:** `scripts/regression_test.sh` (D26) runs all the dbt tests after each of its six loads, and fails if any of them fails.
- **Count:** 24 dbt data tests (the "37" dbt prints is models + seed + tests).

## D28. One load command: `make load BATCH=<folder>` (step 9)
- **What:** a Makefile with three targets: `setup` (venv + pinned packages), `load` (loader, then `dbt build`), `test` (loader tests + regression).
- **`load` stops at the first failure:** a rejected batch exits before dbt runs; a failing error-level test makes `dbt build`, and so `make`, exit non-zero. Warn-level tests are reported but don't fail the load.
- **One database setting:** the loader now defaults to `$DUCKDB_PATH`, the same variable `profiles.yml` reads, so one setting points both at the same database.
- **`--profiles-dir .`** so a `DBT_PROFILES_DIR` set elsewhere on the machine can't point dbt at another project (this happened during development).
- **Why make:** it is on every macOS/Linux machine and each target is two or three plain commands. On Windows, run the same commands by hand (listed in the README).

## D29. CSV exports (step 10)
- **Command:** `make export` writes `exports/fct_orders.csv` (32 rows) and `exports/fct_order_status_history.csv` (79 rows).
- **Built in a fresh database** (`target/export.duckdb`) from batch 1 then batch 2, with `make load`, so the files always show exactly "after batches 1+2", whatever is in the working warehouse.
- **Columns:** every mart column except `_loaded_at` (a load time that changes on every run). Timestamps in UTC. Sorted by client and order (history also by `valid_from`), so the files are stable and easy to diff.
- **Checked:** 10007 finance_type empty + conflict flag, 10015 first paid 14:59 (late event 90070), 10016 soft deleted, current-status counts 3/5/2/13/9.

## D30. Fixes after the final independent review
A fresh review session ran the README steps on a copy and tried made-up batches. Fixed:
- **Other offset formats.** `Z`, `+0100` and `+01` were silently read as local time, a wrong UTC time with no audit line. `to_utc` now accepts them, and holds back anything else that doesn't end in a time or a known offset.
- **Conflicts across batches → the latest batch wins.** Before, a later batch re-sending an order or event with the same key and different content held back *both* copies. When the earlier copy was the only version, the incremental mart kept the old row but a full refresh dropped it, so the two disagreed. Now only disagreement *inside one batch* is a conflict; between batches the latest batch wins, the same rule as attributes (D8, D26). An identical copy re-sent later now carries the later `_batch_id`. My choice over "earliest wins", so all three sources follow one rule.
- **Empty first build.** If the marts were first built empty (a header-only batch), the watermark was null and later loads never filled them. Fixed with a `coalesce`.
- **Regression script** now fails when `dbt build` or the full refresh fails.
- **Small checks:** attribute codes and values are lowercased like statuses; empty keys and a negative price are held back; a file that isn't UTF-8 rejects the batch with a clear message.
- **Documented, not coded:** after changing the seed (e.g. a new client) run `dbt build --full-refresh` or reload the batch; a reload that *removes* rows needs a full refresh too, because the marts only rebuild orders with rows loaded since the last run.
- **Edge-case batch:** new rows for each fix (10004, 90012, 20016, 10012, an empty `event_id`); expected files updated and checked by hand.
