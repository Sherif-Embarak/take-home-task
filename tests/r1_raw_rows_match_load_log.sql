-- R1 (D19): the rows in each raw table match the row count the loader logged for the batch's latest load.
with latest_log as (
    select batch_id, source_table, row_count
    from {{ source('raw', '_load_log') }}
    qualify row_number() over (partition by batch_id, source_table order by loaded_at desc) = 1
),

raw_counts as (
    select _batch_id as batch_id, 'orders' as source_table, count(*) as row_count from {{ source('raw', 'orders') }} group by _batch_id
    union all
    select _batch_id, 'order_status_history', count(*) from {{ source('raw', 'order_status_history') }} group by _batch_id
    union all
    select _batch_id, 'order_attributes', count(*) from {{ source('raw', 'order_attributes') }} group by _batch_id
    union all
    select _batch_id, 'customers', count(*) from {{ source('raw', 'customers') }} group by _batch_id
)

select l.batch_id, l.source_table, l.row_count as logged_rows, coalesce(r.row_count, 0) as raw_rows
from latest_log as l
left join raw_counts as r on r.batch_id = l.batch_id and r.source_table = l.source_table
where l.row_count <> coalesce(r.row_count, 0)
