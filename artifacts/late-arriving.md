# Late-arriving data: review

## How the extract seems to work (inferred)
Each client's batch selects rows **written** after the previous cut-off (`inserted_at` / `updated_at`), per client:

| Client | Batch 1 last write (UTC) | Batch 2 first write (UTC) |
|--------|--------------------------|---------------------------|
| BRANDA | 2026-11-02 14:59:40 | 2026-11-02 15:01:00 |
| BRANDB | 2026-11-02 03:00:00 | 2026-11-03 10:05:00 |

The windows don't overlap, and each client has its own cut-off. A row's **write time** decides which batch it lands in. Its **business time** (`event_time`) can be earlier.

## Cases

| # | Case | In the sample? | Risk if handled naively | Handling |
|---|------|----------------|-------------------------|----------|
| L1 | **Late event across batches.** The event happened before the last batch's cut-off but was written after it | **Yes: 90070.** BRANDA 10015 paid at 14:59:00, written 15:01:00. Batch 1's last event is 90069 at 14:59:40. | An incremental filter `event_time > max(event_time already loaded)` would **silently drop the payment**: 10015 stays `reserved` in history and `first_paid_at` is null. | Never use `event_time` as a watermark. Raw is append-only per batch; `int_order_events` dedupes on `event_id`. |
| L2 | **Late event inserted *between* known events** | Not in the sample (90070 lands after 10015's last known event) | An append-only history leaves the earlier row's `valid_to` wrong and the timeline overlapping | Rebuild the full timeline (`lead(event_time)`) for **every order touched by the batch**, not just append rows |
| L3 | **Earlier `paid` event arrives late** | Not in the sample | `first_paid_at` stays at the later value | `first_paid_at = min(event_time) where status = 'paid'`, recomputed for orders touched by the batch |
| L4 | **History for past dates changes after the fact** | Yes, follows from L1: "status of 10015 at 2026-11-02 15:00 UTC" was `reserved` after batch 1 and `paid` after batch 2 | Reports re-run for a past date give different answers, with no explanation | Keep `inserted_at` and `batch_id` on every history row, so both questions can be answered: *what was true* (`event_time`) and *what we knew then* (`batch_id` / `inserted_at`). Log L1 cases to `data_audit`. |
| L5 | **Order row write time ≠ business time** | Yes: 10015 `orders.updated_at` = 15:01 (write), paid at 14:59 (event) | Using `updated_at` as "status changed at" is off by the lag | `updated_at` is only used to pick the latest version of an order row. Status times always come from events. |
| L6 | **Batches loaded out of order / an old batch reloaded** | Possible in operations (e.g. rerunning batch 1 after batch 2) | A stale order row (older `updated_at`) overwrites the newer state | The latest version per key is chosen by `updated_at` (ties broken by batch load order), **never** by "last loaded wins". Reloading a batch replaces that batch's raw rows, so the result doesn't change. |
| L7 | **Order arrives before its customer** (early-arriving fact) | No: new customers 1013 and 2008 arrive in the same batch as their orders | Inner join drops the order from fct_orders | fct_orders keeps `customer_id` without joining to customers, so nothing is dropped. Orphans are not flagged: a known gap. |
| L8 | **Event arrives before its order row** | No (0 orphan events) | The event is lost, or history exists for an order missing from fct_orders | The event is kept in history (no join to orders); `fct_orders` gets the order once its row arrives. Orphans are not listed in `data_audit`: a known gap. |

## What we tell RockarTech / put in the README
- Our assumption: the extract selects by write time, with a separate cut-off for each client. Can they confirm the extract query and whether the cut-off is inclusive or exclusive?
- Business-time history for past dates can change after a later batch, which is expected with late events. Late events are logged in `data_audit`.
- Not handled: events deleted in the source (we only ever see inserts).
