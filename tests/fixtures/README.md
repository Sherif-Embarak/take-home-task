# Test fixtures

`batch_3_edge_cases/` is a made-up batch loaded after `data/batch_1` and `data/batch_2` by `scripts/regression_test.sh`.
Every row is there for one case. `expected/` holds the marts and `data_audit` after all three batches, checked by hand.

| Order / row | Case | Expected result |
|---|---|---|
| BRANDA 10018 | new order, `deposit_paid` attribute missing | loaded; `is_deposit_paid` null; audit "no deposit_paid" |
| BRANDA 10008 | reserved → paid; order row and event 90081 each sent twice | paid; copies dropped (audit) |
| BRANDA 10008 | finance_type changes cash → hp (RockarTech: attributes can change) | hp; still hp after batch 1 is reloaded (D26) |
| BRANDB 20006 | paid event 90082 arrives 2 days late; `event_time` has no offset | paid; `first_paid_at` 2026-11-02 08:00 UTC (Amsterdam fallback); audit "late event" |
| BRANDA 10017 | two versions with the same `updated_at`, different price | both held back; stays reserved at 28995.00 (audit) |
| BRANDB 20007 | soft deleted | kept, `is_deleted` true (audit) |
| BRANDA 10014 | status `CANCELED` / `Canceled` | `cancelled` (audit) |
| BRANDA 10014 | `part_exchange = Y`, unknown attribute `colour` | both held back; `has_part_exchange` stays true (audit) |
| BRANDA 10013 | two finance_types in one batch (cash, pcp); status `shipped` | finance_type stays hp, `has_attribute_conflict` true; status row held back, stays paid (audit) |
| BRANDA 10013 | late `paid` event 90087 (20:00) between reserved (02:00) and the known paid (22:00): L2 and L3 | reserved closes at 20:00; `first_paid_at` moves to 20:00; audit "late event" |
| BRANDA 10018 | event 90084 sent as reserved and as cancelled | both held back; history shows only `created` (audit) |
| BRANDC 30001 | unknown client | held back (audit) |
| BRANDA 10011, 10003 | bad `total_price`, bad `updated_at`; bad `event_time` on 90086 | held back; orders keep their batch 2 / batch 1 state (audit) |
| BRANDA 10002 | event 90079 re-sent unchanged from batch 2 | one row; `_batch_id` becomes this batch (latest batch wins, D30) |
| BRANDA 10004, event 90012 | re-sent from batch 1 with the same `updated_at` but a new price / event_time | latest batch wins: 52200.00; `created` from 06:05 (D30) |
| BRANDB 20016 | new order; times with `Z` and `+0100`; attributes `Finance_Type = PCP`, `YES`, ` No` | times 10:00 UTC; pcp, part exchange true, deposit false |
| BRANDB 20016 | event 90089 with time `... UTC` | held back as bad timestamp; history shows only `created` (audit) |
| BRANDA 10012 | negative `total_price` | held back; keeps its batch 1 state (audit) |
| BRANDA (no id) | event with empty `event_id` | held back as empty required value (audit) |
| BRANDA 1001 (customer) | `marketing_opt_in = maybe` | held back (audit) |
| BRANDA 10007 (batch 1) | two finance_types, no earlier batch | finance_type null, `has_attribute_conflict` true (D8) |
