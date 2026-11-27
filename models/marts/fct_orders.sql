{{ config(
    materialized='incremental',
    incremental_strategy='delete+insert',
    unique_key=['client_code', 'order_id']
) }}

-- One row per order with its current state, finance type and first paid time.
-- Current state comes from the latest order row. Status times come from events (D14, D22).
-- Incremental: an order is rebuilt when any of its source rows (order, attribute or event,
-- valid or held back) arrived since the last run.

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
        min(case when status = 'paid' then event_time end) as first_paid_at
    from {{ ref('int_order_events') }}
    group by client_code, order_id
),

source_loads as (
    select * from {{ ref('int_order_loads') }}
)

select
    o.client_code,
    o.order_id,
    o.customer_id,
    o.order_ref,
    o.status,
    o.total_price,
    o.currency,
    a.finance_type,
    coalesce(a.has_attribute_conflict, false)          as has_attribute_conflict,
    a.has_part_exchange,
    a.is_deposit_paid,
    e.first_paid_at,
    o.created_at,
    o.updated_at,
    o.deleted_at is not null                           as is_deleted,
    o.deleted_at,
    l._loaded_at
from orders as o
left join attributes as a on a.client_code = o.client_code and a.order_id = o.order_id
left join events as e     on e.client_code = o.client_code and e.order_id = o.order_id
inner join source_loads as l on l.client_code = o.client_code and l.order_id = o.order_id

{% if is_incremental() %}
where l._loaded_at > coalesce((select max(_loaded_at) from {{ this }}), '1900-01-01')
{% endif %}
