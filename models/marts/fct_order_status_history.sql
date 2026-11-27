{{ config(
    materialized='incremental',
    incremental_strategy='delete+insert',
    unique_key=['client_code', 'order_id']
) }}

-- One row per status an order was in, and the period it was in it (D4, D16).
-- Incremental: every order with source rows loaded since the last run is rebuilt from ALL
-- its events, so a late event lands in the right place (late-arriving.md L1-L3).

with events as (
    select * from {{ ref('int_order_events') }}
),

source_loads as (
    select * from {{ ref('int_order_loads') }}
)

select
    e.client_code,
    e.order_id,
    e.event_id,
    e.status,
    e.event_time                                 as valid_from,
    lead(e.event_time) over order_events         as valid_to,
    lead(e.event_time) over order_events is null as is_current,
    e.inserted_at,
    e._batch_id,
    l._loaded_at
from events as e
inner join source_loads as l on l.client_code = e.client_code and l.order_id = e.order_id

{% if is_incremental() %}
where l._loaded_at > coalesce((select max(_loaded_at) from {{ this }}), '1900-01-01')
{% endif %}

window order_events as (
    partition by e.client_code, e.order_id order by e.event_time, e.inserted_at, e.event_id
)
