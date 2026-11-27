{{ config(severity='warn') }}
-- R2 (D19): the order rows and the status events tell the same story. A warning, not an error:
-- the two come from different source tables and a held-back row on one side can make them differ.
with latest_event as (
    select client_code, order_id, status, valid_from
    from {{ ref('fct_order_status_history') }}
    where is_current
),

created_event as (
    select client_code, order_id, min(valid_from) as created_at
    from {{ ref('fct_order_status_history') }}
    where status = 'created'
    group by client_code, order_id
)

select o.client_code, o.order_id, 'status differs from latest event' as problem
from {{ ref('fct_orders') }} as o
inner join latest_event as e on e.client_code = o.client_code and e.order_id = o.order_id
where o.status <> e.status

union all
select o.client_code, o.order_id, 'created_at differs from created event'
from {{ ref('fct_orders') }} as o
inner join created_event as c on c.client_code = o.client_code and c.order_id = o.order_id
where o.created_at <> c.created_at

union all
select client_code, order_id, 'paid or delivered without first_paid_at'
from {{ ref('fct_orders') }}
where status in ('paid', 'delivered') and first_paid_at is null

union all
select h.client_code, h.order_id, 'events for an order not in fct_orders'
from {{ ref('fct_order_status_history') }} as h
where h.is_current
  and not exists (
    select 1 from {{ ref('fct_orders') }} as o where o.client_code = h.client_code and o.order_id = h.order_id
)
