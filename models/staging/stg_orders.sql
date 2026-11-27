-- One row per raw order row: typed, UTC, normalised status (D10, D14).
-- No dedupe here. _issue is set when the row can't be trusted (D17).
with typed as (
    select
        o.client_code,
        o.order_id,
        o.customer_id,
        o.order_ref,
        {{ normalise_status('o.status') }}            as status,
        o.status                                      as status_raw,
        try_cast(o.total_price as decimal(12, 2))     as total_price,
        o.currency,
        {{ to_utc('o.created_at', 'tz.timezone') }}   as created_at,
        {{ to_utc('o.updated_at', 'tz.timezone') }}   as updated_at,
        {{ to_utc('o.deleted_at', 'tz.timezone') }}   as deleted_at,
        o.deleted_at                                  as deleted_at_raw,
        tz.client_code is not null                    as is_known_client,
        o._batch_id,
        o._source_row_number,
        o._loaded_at
    from {{ source('raw', 'orders') }} as o
    left join {{ ref('client_timezones') }} as tz on tz.client_code = o.client_code
)

select
    * exclude (deleted_at_raw, is_known_client),
    case
        when not is_known_client then 'unknown client_code'
        when trim(order_id) = '' or trim(customer_id) = '' or trim(currency) = '' then 'empty required value'
        when status not in {{ accepted_statuses() }} then 'unknown status'
        when created_at is null or updated_at is null then 'bad timestamp'
        when deleted_at is null and deleted_at_raw <> '' then 'bad deleted_at'
        when total_price is null or total_price < 0 then 'bad total_price'
    end as _issue
from typed
