-- Valid status events, one row per (client_code, event_id).
-- Exact copies are dropped (D11). An event_id seen with different content is held back (D11, D17).
with valid as (
    select * from {{ ref('stg_order_status_history') }}
    where _issue is null
),

conflicts as (
    select client_code, event_id
    from valid
    group by client_code, event_id
    having count(distinct (order_id, status, event_time)) > 1
)

select *
from valid as v
where not exists (
    select 1 from conflicts as c
    where c.client_code = v.client_code and c.event_id = v.event_id
)
-- keep the first copy loaded
qualify row_number() over (
    partition by client_code, event_id order by _loaded_at, _source_row_number
) = 1
