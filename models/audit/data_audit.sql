-- What the pipeline did with each batch: rows held back, dropped, changed or flagged (D12).
-- Rebuilt on every run from staging. Query one batch with: where batch_id = 'batch_3'
-- "union" (not "union all") so a duplicated source row gives one audit line, not two.

-- 1. Rows that failed a staging check (D17)
select _batch_id as batch_id, 'orders' as source_table, client_code, order_id as record_key,
       _issue as issue, 'held back' as action
from {{ ref('stg_orders') }} where _issue is not null

union
select _batch_id, 'order_status_history', client_code, event_id, _issue, 'held back'
from {{ ref('stg_order_status_history') }} where _issue is not null

union
select _batch_id, 'order_attributes', client_code, order_id || '/' || attribute_code, _issue, 'held back'
from {{ ref('stg_order_attributes') }} where _issue is not null

union
select _batch_id, 'customers', client_code, customer_id, _issue, 'held back'
from {{ ref('stg_customers') }} where _issue is not null

-- 2. Same order and updated_at, different content, in one batch (D11)
union
select o._batch_id, 'orders', o.client_code, o.order_id,
       'conflicting versions with the same updated_at', 'held back, order uses its latest non-conflicting version'
from {{ ref('stg_orders') }} as o
where o._issue is null
  and (o._batch_id, o.client_code, o.order_id, o.updated_at) in (
      select (_batch_id, client_code, order_id, updated_at) from {{ ref('stg_orders') }}
      where _issue is null
      group by _batch_id, client_code, order_id, updated_at
      having count(distinct (customer_id, order_ref, status, total_price, currency, created_at, deleted_at)) > 1
  )

-- 3. Same event_id, different content, in one batch (D11)
union
select e._batch_id, 'order_status_history', e.client_code, e.event_id,
       'conflicting versions of the same event', 'held back'
from {{ ref('stg_order_status_history') }} as e
where e._issue is null
  and (e._batch_id, e.client_code, e.event_id) in (
      select (_batch_id, client_code, event_id) from {{ ref('stg_order_status_history') }}
      where _issue is null
      group by _batch_id, client_code, event_id
      having count(distinct (order_id, status, event_time)) > 1
  )

-- 4. Exact duplicate rows in one batch (F1)
union
select _batch_id, 'orders', client_code, order_id, 'exact duplicate row', 'extra copies dropped'
from {{ ref('stg_orders') }}
group by _batch_id, client_code, order_id, customer_id, order_ref, status_raw, total_price,
         currency, created_at, updated_at, deleted_at
having count(*) > 1

union
select _batch_id, 'order_status_history', client_code, event_id, 'exact duplicate row', 'extra copies dropped'
from {{ ref('stg_order_status_history') }}
group by _batch_id, client_code, event_id, order_id, status_raw, event_time, inserted_at
having count(*) > 1

-- 5. Different values for the same attribute in one batch (D8)
union
select _batch_id, 'order_attributes', client_code, order_id || '/' || attribute_code,
       attribute_code || ' has ' || count(distinct value) || ' values: ' || string_agg(distinct value, ', ' order by value),
       'held back, keeps its value from an earlier batch (null if none), has_attribute_conflict = true'
from {{ ref('stg_order_attributes') }}
where _issue is null
group by _batch_id, client_code, order_id, attribute_code
having count(distinct value) > 1

-- 6. Order that never received one of its attributes (D13 monitoring)
union
select o._batch_id, 'order_attributes', o.client_code, o.order_id || '/' || x.attribute_code,
       'no ' || x.attribute_code, 'loaded with ' || x.attribute_code || ' null'
from {{ ref('int_orders') }} as o
cross join (values ('finance_type'), ('part_exchange'), ('deposit_paid')) as x(attribute_code)
where not exists (
    select 1 from {{ ref('stg_order_attributes') }} as a
    where a._issue is null and a.client_code = o.client_code and a.order_id = o.order_id
      and a.attribute_code = x.attribute_code
)

-- 7. Status spelling normalised (D14)
union
select _batch_id, 'orders', client_code, order_id,
       'status ''' || status_raw || ''' normalised', 'loaded as ''' || status || ''''
from {{ ref('stg_orders') }} where _issue is null and status_raw <> status

union
select _batch_id, 'order_status_history', client_code, event_id,
       'status ''' || status_raw || ''' normalised', 'loaded as ''' || status || ''''
from {{ ref('stg_order_status_history') }} where _issue is null and status_raw <> status

-- 8. Event written after it happened (late-arriving.md L1)
union
select _batch_id, 'order_status_history', client_code, event_id,
       'late event: inserted ' || (inserted_at - event_time) || ' after event_time',
       'placed by event_time'
from {{ ref('int_order_events') }} where inserted_at > event_time

-- 9. Soft-deleted orders (D9)
union
select _batch_id, 'orders', client_code, order_id, 'soft deleted in source', 'kept, is_deleted = true'
from {{ ref('int_orders') }} where deleted_at is not null
