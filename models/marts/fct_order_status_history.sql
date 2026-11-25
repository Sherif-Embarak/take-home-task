{{ config(
    materialized='incremental',
    incremental_strategy='delete+insert',
    unique_key=['client_code', 'order_id']
) }}

-- One row per status an order was in, and the period it was in it (D4, D16).
-- Incremental: every order with events loaded since the last run is rebuilt from ALL
-- its events, so a late event lands in the right place (late-arriving.md L1-L3).

with events as (
    select * from {{ ref('int_order_events') }}
)

{% if is_incremental() %}
, touched_orders as (
    select distinct client_code, order_id
    from events
    where _loaded_at > (select max(_loaded_at) from {{ this }})
)
{% endif %}

select
    client_code,
    order_id,
    event_id,
    status,
    event_time                                   as valid_from,
    lead(event_time) over order_events           as valid_to,
    lead(event_time) over order_events is null   as is_current,
    inserted_at,
    _batch_id,
    -- latest load that touched this order; used as the watermark for the next run
    max(_loaded_at) over (partition by client_code, order_id) as _loaded_at
from events as e

{% if is_incremental() %}
where exists (
    select 1 from touched_orders as t
    where t.client_code = e.client_code and t.order_id = e.order_id
)
{% endif %}

window order_events as (
    partition by client_code, order_id order by event_time, inserted_at, event_id
)
