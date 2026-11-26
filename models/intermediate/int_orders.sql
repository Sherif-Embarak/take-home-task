-- Latest valid version of each order (D11, D17, late-arriving.md L6).
-- Latest = highest updated_at, never "last loaded", so reloading an old batch can't overwrite newer data.
-- If the same order and updated_at arrive with different content, all those copies are held back
-- and the order falls back to its latest version that is not in conflict.
with valid as (
    select * from {{ ref('stg_orders') }}
    where _issue is null
),

conflicts as (
    select client_code, order_id, updated_at
    from valid
    group by client_code, order_id, updated_at
    having count(distinct (customer_id, order_ref, status, total_price, currency, created_at, deleted_at)) > 1
)

select *
from valid as v
where not exists (
    select 1 from conflicts as c
    where c.client_code = v.client_code and c.order_id = v.order_id and c.updated_at = v.updated_at
)
qualify row_number() over (
    partition by client_code, order_id order by updated_at desc, _loaded_at desc, _source_row_number desc
) = 1
