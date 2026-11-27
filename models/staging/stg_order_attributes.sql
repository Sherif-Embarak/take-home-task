-- One row per raw attribute row (name/value pairs). Pivoting happens later.
-- Codes and values are lowercased, like statuses, so PCP and pcp are the same value.
with typed as (
    select
        a.client_code,
        a.order_id,
        lower(trim(a.attribute_code))   as attribute_code,
        lower(trim(a.value))            as value,
        tz.client_code is not null      as is_known_client,
        a._batch_id,
        a._source_row_number,
        a._loaded_at
    from {{ source('raw', 'order_attributes') }} as a
    left join {{ ref('client_timezones') }} as tz on tz.client_code = a.client_code
)

select
    * exclude (is_known_client),
    case
        when not is_known_client then 'unknown client_code'
        when trim(order_id) = '' then 'empty required value'
        when attribute_code not in ('finance_type', 'part_exchange', 'deposit_paid') then 'unknown attribute_code'
        when value = '' then 'empty value'
        when attribute_code in ('part_exchange', 'deposit_paid') and value not in ('yes', 'no') then 'bad yes/no value'
    end as _issue
from typed
