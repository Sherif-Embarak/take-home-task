-- Latest load time of ANY source row for each order (order, attribute or event,
-- valid or held back). The marts use it to find orders to rebuild, and store it
-- as the watermark for the next incremental run (D24).
select client_code, order_id, max(_loaded_at) as _loaded_at
from (
    select client_code, order_id, _loaded_at from {{ ref('stg_orders') }}
    union all
    select client_code, order_id, _loaded_at from {{ ref('stg_order_attributes') }}
    union all
    select client_code, order_id, _loaded_at from {{ ref('stg_order_status_history') }}
) as all_rows
group by client_code, order_id
