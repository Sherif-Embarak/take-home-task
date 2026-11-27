-- R1 (D19): every order and event in raw is accounted for.
--   a) every valid order / event (intermediate) reached its mart
--   b) every order / event with no valid version is listed in data_audit as held back

select 'valid order missing from fct_orders' as problem, i.client_code, i.order_id as record_key
from {{ ref('int_orders') }} as i
where not exists (
    select 1 from {{ ref('fct_orders') }} as f where f.client_code = i.client_code and f.order_id = i.order_id
)

union all
select 'valid event missing from history', i.client_code, i.event_id
from {{ ref('int_order_events') }} as i
where not exists (
    select 1 from {{ ref('fct_order_status_history') }} as h where h.client_code = i.client_code and h.event_id = i.event_id
)

union all
select 'order dropped without an audit line', r.client_code, r.order_id
from {{ source('raw', 'orders') }} as r
where not exists (
    select 1 from {{ ref('int_orders') }} as i where i.client_code = r.client_code and i.order_id = r.order_id
)
  and not exists (
    select 1 from {{ ref('data_audit') }} as a
    where a.source_table = 'orders' and a.client_code = r.client_code and a.record_key = r.order_id
      and a.action like 'held back%'
)

union all
select 'event dropped without an audit line', r.client_code, r.event_id
from {{ source('raw', 'order_status_history') }} as r
where not exists (
    select 1 from {{ ref('int_order_events') }} as i where i.client_code = r.client_code and i.event_id = r.event_id
)
  and not exists (
    select 1 from {{ ref('data_audit') }} as a
    where a.source_table = 'order_status_history' and a.client_code = r.client_code and a.record_key = r.event_id
      and a.action like 'held back%'
)
