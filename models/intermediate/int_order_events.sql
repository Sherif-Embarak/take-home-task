-- Valid status events, one row per (client_code, event_id).
-- Exact copies are dropped (D11). If one batch sends an event_id with different content,
-- those copies are held back (D11, D17). Across batches, the latest batch wins (D26).
with valid as (
    select e.*, b.first_loaded_at as _batch_first_loaded_at
    from {{ ref('stg_order_status_history') }} as e
    inner join {{ ref('stg_batches') }} as b on b.batch_id = e._batch_id
    where e._issue is null
),

conflicts as (
    select _batch_id, client_code, event_id
    from valid
    group by _batch_id, client_code, event_id
    having count(distinct (order_id, status, event_time)) > 1
)

select * exclude (_batch_first_loaded_at)
from valid as v
where not exists (
    select 1 from conflicts as c
    where c._batch_id = v._batch_id and c.client_code = v.client_code and c.event_id = v.event_id
)
qualify row_number() over (
    partition by client_code, event_id order by _batch_first_loaded_at desc, _source_row_number
) = 1
