-- R3 (D19): the incremental marts hold the same orders, events and money as the intermediate views,
-- which are recomputed from all of raw on every run. A difference means an incremental run went wrong.
with mart_orders as (
    select client_code, currency, count(*) as orders, sum(total_price) as total_price
    from {{ ref('fct_orders') }}
    group by client_code, currency
),

int_orders as (
    select client_code, currency, count(*) as orders, sum(total_price) as total_price
    from {{ ref('int_orders') }}
    group by client_code, currency
),

mart_events as (
    select client_code, count(*) as events from {{ ref('fct_order_status_history') }} group by client_code
),

int_events as (
    select client_code, count(*) as events from {{ ref('int_order_events') }} group by client_code
)

select coalesce(m.client_code, i.client_code) as client_code, 'orders or money differ' as problem
from mart_orders as m
full join int_orders as i on i.client_code = m.client_code and i.currency = m.currency
where m.orders is distinct from i.orders or m.total_price is distinct from i.total_price

union all
select coalesce(m.client_code, i.client_code), 'event count differs'
from mart_events as m
full join int_events as i on i.client_code = m.client_code
where m.events is distinct from i.events
