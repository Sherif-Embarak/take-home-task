-- One row per raw attribute row (name/value pairs). Pivoting happens later.
select
    a.client_code,
    a.order_id,
    trim(a.attribute_code)   as attribute_code,
    trim(a.value)            as value,
    a._batch_id,
    a._source_row_number,
    a._loaded_at,
    case
        when tz.client_code is null then 'unknown client_code'
        when trim(a.attribute_code) not in ('finance_type', 'part_exchange', 'deposit_paid') then 'unknown attribute_code'
        when trim(a.value) = '' then 'empty value'
        when trim(a.attribute_code) in ('part_exchange', 'deposit_paid') and trim(a.value) not in ('yes', 'no') then 'bad yes/no value'
    end as _issue
from {{ source('raw', 'order_attributes') }} as a
left join {{ ref('client_timezones') }} as tz on tz.client_code = a.client_code
