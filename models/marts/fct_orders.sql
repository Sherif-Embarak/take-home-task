{{ config(
    materialized='incremental',
    incremental_strategy='delete+insert',
    unique_key=['client_code', 'order_id']
) }}

-- One row per order with its current state, finance type and first paid time.
-- Current state comes from the latest order row. Status times come from events (D14, D22).
-- Incremental: orders with any new order, attribute or event row since the last run are rebuilt.

with orders as (
    select * from {{ ref('int_orders') }}
),

attributes as (
    select * from {{ ref('int_order_attributes') }}
),

events as (
    select
        client_code,
        order_id,
        min(case when status = 'paid' then event_time end) as first_paid_at,
        max(_loaded_at)                                    as _loaded_at
    from {{ ref('int_order_events') }}
    group by client_code, order_id
)

{% if is_incremental() %}
, touched_orders as (
    select client_code, order_id from orders     where _loaded_at > (select max(_loaded_at) from {{ this }})
    union
    select client_code, order_id from attributes where _loaded_at > (select max(_loaded_at) from {{ this }})
    union
    select client_code, order_id from events     where _loaded_at > (select max(_loaded_at) from {{ this }})
)
{% endif %}

select
    o.client_code,
    o.order_id,
    o.customer_id,
    o.order_ref,
    o.status,
    o.total_price,
    o.currency,
    a.finance_type,
    coalesce(a.has_finance_type_conflict, false)       as has_finance_type_conflict,
    a.has_part_exchange,
    a.is_deposit_paid,
    e.first_paid_at,
    o.created_at,
    o.updated_at,
    o.deleted_at is not null                           as is_deleted,
    o.deleted_at,
    -- latest load that touched this order; used as the watermark for the next run
    greatest(o._loaded_at, a._loaded_at, e._loaded_at) as _loaded_at
from orders as o
left join attributes as a on a.client_code = o.client_code and a.order_id = o.order_id
left join events as e     on e.client_code = o.client_code and e.order_id = o.order_id

{% if is_incremental() %}
where exists (
    select 1 from touched_orders as t
    where t.client_code = o.client_code and t.order_id = o.order_id
)
{% endif %}
