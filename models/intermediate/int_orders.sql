-- Latest valid version of each order (D11, D17, late-arriving.md L6).
-- Latest = highest updated_at, never "last loaded", so reloading an old batch can't overwrite newer data.
-- Same updated_at in several batches: the copy from the latest batch wins (D26).
-- If one batch sends the same order and updated_at with different content, those copies are held back
-- and the order falls back to its latest version that is not in conflict.
with valid as (
    select o.*, b.first_loaded_at as _batch_first_loaded_at
    from {{ ref('stg_orders') }} as o
    inner join {{ ref('stg_batches') }} as b on b.batch_id = o._batch_id
    where o._issue is null
),

conflicts as (
    select _batch_id, client_code, order_id, updated_at
    from valid
    group by _batch_id, client_code, order_id, updated_at
    having count(distinct (customer_id, order_ref, status, total_price, currency, created_at, deleted_at)) > 1
)

select * exclude (_batch_first_loaded_at)
from valid as v
where not exists (
    select 1 from conflicts as c
    where c._batch_id = v._batch_id and c.client_code = v.client_code
      and c.order_id = v.order_id and c.updated_at = v.updated_at
)
qualify row_number() over (
    partition by client_code, order_id order by updated_at desc, _batch_first_loaded_at desc, _source_row_number
) = 1
