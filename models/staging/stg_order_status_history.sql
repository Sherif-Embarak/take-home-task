-- One row per raw event row: typed, UTC, normalised status (D10, D14).
with typed as (
    select
        e.client_code,
        e.order_id,
        e.event_id,
        {{ normalise_status('e.status') }}            as status,
        e.status                                      as status_raw,
        {{ to_utc('e.event_time', 'tz.timezone') }}   as event_time,
        {{ to_utc('e.inserted_at', 'tz.timezone') }}  as inserted_at,
        tz.client_code is not null                    as is_known_client,
        e._batch_id,
        e._source_row_number,
        e._loaded_at
    from {{ source('raw', 'order_status_history') }} as e
    left join {{ ref('client_timezones') }} as tz on tz.client_code = e.client_code
)

select
    * exclude (is_known_client),
    case
        when not is_known_client then 'unknown client_code'
        when trim(event_id) = '' or trim(order_id) = '' then 'empty required value'
        when status not in {{ accepted_statuses() }} then 'unknown status'
        when event_time is null or inserted_at is null then 'bad timestamp'
    end as _issue
from typed
