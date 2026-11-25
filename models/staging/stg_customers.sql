-- One row per raw customer row: typed, UTC. Contains personal data (F10).
with typed as (
    select
        c.client_code,
        c.customer_id,
        c.email,
        c.first_name,
        c.postcode,
        case upper(trim(c.marketing_opt_in)) when 'Y' then true when 'N' then false end as marketing_opt_in,
        {{ to_utc('c.updated_at', 'tz.timezone') }}   as updated_at,
        tz.timezone                                   as client_timezone,
        tz.client_code is not null                    as is_known_client,
        c._batch_id,
        c._source_row_number,
        c._loaded_at
    from {{ source('raw', 'customers') }} as c
    left join {{ ref('client_timezones') }} as tz on tz.client_code = c.client_code
)

select
    * exclude (is_known_client),
    case
        when not is_known_client then 'unknown client_code'
        when updated_at is null then 'bad timestamp'
        when marketing_opt_in is null then 'bad marketing_opt_in'
    end as _issue
from typed
