-- Every order in the history has exactly one current status.
select client_code, order_id, count(*) filter (where is_current) as current_rows
from {{ ref('fct_order_status_history') }}
group by client_code, order_id
having count(*) filter (where is_current) <> 1
