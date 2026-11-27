-- No two status periods of the same order overlap, so "status on a date" has one answer.
select a.client_code, a.order_id, a.event_id, b.event_id as overlapping_event_id
from {{ ref('fct_order_status_history') }} as a
inner join {{ ref('fct_order_status_history') }} as b
    on b.client_code = a.client_code and b.order_id = a.order_id and b.event_id <> a.event_id
where a.valid_from < coalesce(b.valid_to, 'infinity')
  and b.valid_from < coalesce(a.valid_to, 'infinity')
