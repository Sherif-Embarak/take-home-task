# Data findings

Source: [profiling/profile_batches.py](profiling/profile_batches.py), run on batches 1+2. Output: [profiling/profile_batch_1_2_output.txt](profiling/profile_batch_1_2_output.txt).
To profile a new batch, put its folder (named `batch_<something>`) in a folder and pass that parent folder: `python artifacts/profiling/profile_batches.py <parent folder>`.

Status: **open** = needs a decision · **decided** = handling agreed (see decisions.md) · **ok** = checked, nothing wrong.

## Volumes
| Table | Batch 1 | Batch 2 |
|-------|--------:|--------:|
| orders | 33 | 10 |
| order_status_history | 71 | 10 |
| order_attributes | 91 | 6 |
| customers | 22 | 4 |

## Issues

| # | Finding | Evidence | Proposed handling | Status |
|---|---------|----------|-------------------|--------|
| F1 | **Exact duplicate rows** in one batch | orders: BRANDA 10004, 10012 and BRANDB 20004 each appear twice in batch_1. events: 90019 and 90040 appear twice in batch_1. Every copy is identical. | Dedupe in the intermediate models and list in `data_audit`. A *non-identical* duplicate (same key, different content) in one batch is held back; across batches the latest batch wins. None exist so far. (D11, D30) | decided |
| F2 | **Mixed timezone formats** | BRANDB values carry `+01:00`. BRANDA values have no offset. | Store everything as UTC `timestamptz`. BRANDA: treat as `Europe/London` local time. (D10) | decided |
| F2a | BRANDB offset is a **fixed +01:00 all year**, and matches no real timezone | Of 82 BRANDB values, 10 summer values show `+01:00` (Amsterdam = +02:00) and 72 winter values show `+01:00` (London = +00:00). All 10 summer values are `customers.updated_at`; no order or event is in summer. BRANDB location: `.nl` emails, Dutch postcodes, EUR. | Trust the offset as written (A3). Seed BRANDB = Europe/Amsterdam, used only when an offset is missing. Asked in the email (question 2). fct_orders and history are unaffected. (D10) | decided |
| F2b | The BRANDA assumption makes **no difference in this sample** | All order/event times are 28 Oct – 3 Nov, after UK clocks went back on 25 Oct, so London time = UTC. Customer timestamps from Apr–Oct *are* affected. | Write the assumption down. Ask RockarTech to confirm. (D10) | decided |
| F3 | **Inconsistent spelling of the cancelled status** | `CANCELED`, `Cancelled`, `cancelled` appear in both orders and events | Lowercase, then map the variants to `cancelled`. Accepted values: created, reserved, paid, delivered, cancelled. An unknown value is held back (D17). | decided (D14) |
| F4 | **Soft delete** | BRANDA 10016: status `created`, `deleted_at` 2026-11-03 10:00 (batch_2). There is no matching event. | Keep the order in fct_orders with `is_deleted` and `deleted_at`, rather than dropping it. (D9) | decided |
| F5 | **IDs collide across clients** | customer_id 1001, 1002, 1003 exist in both BRANDA and BRANDB | Key everything on `(client_code, id)` (D5) | decided |
| F6 | **Late-arriving event across batches**: an event's `event_time` falls *before* the previous batch's cut-off | Batch 1's last BRANDA row is 90069 at 14:59:40 (`inserted_at`). Event 90070 (10015 → paid) has `event_time` **14:59:00** but `inserted_at` **15:01:00**, so the extract (which selects by `inserted_at`/`updated_at`) only picked it up in batch 2. `orders.updated_at` for 10015 is 15:01 (when the row was written, not the business time). See [late-arriving.md](late-arriving.md). | Business times come from `event_time`. Incremental logic must **never** filter on `event_time`: dedupe and merge on `event_id`, and recompute history and `first_paid_at` for every order touched by the batch. Log to `data_audit` as info. (D14, D16) | decided (D14, D16) |
| F7 | **Conflicting finance_type** | BRANDA 10007 has *two* finance_type rows (`cash`, `hp`) in batch_1, and no timestamp to tell which is current | RockarTech: a data quality issue, and row order isn't guaranteed. For any attribute, the conflicting rows are held back, the earlier value is kept (null if none), `has_attribute_conflict = true`, and a line goes to `data_audit`. 10007 → null + flag. (D8) | decided, confirmed |
| F8 | **Attributes arrive only once, in the same batch as the order's `created` event.** They have no timestamp and no delete marker. | Batch 1: 30 `created` events, 30 orders with attributes, 91 rows = 30 × 3 + 1 (the 1 is 10007's second finance_type, not a duplicate). Batch 2: 2 `created` events, 2 orders with attributes, 6 rows. In both batches: 0 created orders without attributes, and 0 attributes for orders created in an earlier batch. The 8 *changed* orders in batch 2 have no attribute rows. Every order has exactly `deposit_paid`, `finance_type`, `part_exchange`. (checks: *Attributes arrive in the same batch…*, *Attribute delivery*) | **A1, confirmed by RockarTech:** attributes rarely change, a change comes in the next batch, and no rows means no change (D13). Upsert per `(client_code, order_id, attribute_code)`, so a batch overrides only what it contains. This stays correct if the pattern breaks. ~~Replace the full set for every order in the batch~~ was rejected: it would have wiped the attributes of the 8 changed orders. The latest batch is the one first loaded most recently, so reloads can't bring back old values (D26). An order missing an attribute is listed in `data_audit`. Known gap: an attribute deleted in the source can't be detected. | decided |
| F9 | **Customer changes between batches** | BRANDA 1004 and BRANDB 1002: marketing_opt_in Y→N in batch_2 | Not modelled beyond staging (D15, revised). The README notes how SCD2 would be done. | decided (D15) |
| F10 | **Personal data** in customers | email, first_name, postcode | Keep out of fct_orders and expose only the customer key. Note masking/access in the README. | decided (D14) |
| F11 | Each client uses **one currency** | BRANDA = GBP, BRANDB = EUR | Keep `currency` beside `total_price`. Don't sum across clients without conversion. | ok |
| F12 | Files use **Windows line endings** (`\r\n`) | Every CSV in both batches | The loader reads with the `csv` module and `newline=""`, so there's nothing to clean. Found when a hand-made test file broke. | ok |

## Checked and clean (good candidates for tests)
- No events, attributes or orders refer to an order or customer that doesn't exist.
- Every order has at least one status event.
- For every order, the latest event status matches `orders.status` (once casing is fixed).
- Every paid/delivered order has exactly one `paid` event, so `first_paid_at` is always available.
- **Event IDs are not in time order:** 90070 (event_time 14:59:00) has a higher ID than 90069 (14:59:40), because of the late arrival in F6. So the history is ordered by `event_time`, never by `event_id` (`event_id` is only the last tie-breaker, and there are no ties on `(order, event_time)` in the sample).
- Every status path is a prefix of created → reserved → paid → delivered, or created → reserved → cancelled. There are no backward moves.
- `order_ref` = `A-`/`B-` + order_id for every row. This describes the sample only. **Not a gate**: a new client could use another format.
- `total_price` always has 2 decimal places, and nothing is null in key columns.
