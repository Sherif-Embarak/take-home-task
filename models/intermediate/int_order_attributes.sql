-- One row per order with its attributes as columns (D8, D13).
-- Each attribute keeps its latest value: later batch first, then later row in the file.
-- A finance_type with two different values in the same batch is flagged as a conflict (order 10007).
with ranked as (
    select
        *,
        row_number() over (
            partition by client_code, order_id, attribute_code
            order by _loaded_at desc, _source_row_number desc
        ) as row_rank,
        count(distinct value) over (
            partition by client_code, order_id, attribute_code, _batch_id
        ) as values_in_batch
    from {{ ref('stg_order_attributes') }}
    where _issue is null
)

select
    client_code,
    order_id,
    max(case when attribute_code = 'finance_type' then value end)                     as finance_type,
    bool_or(attribute_code = 'finance_type' and values_in_batch > 1)                  as has_finance_type_conflict,
    max(case when attribute_code = 'part_exchange' then value = 'yes' end)            as has_part_exchange,
    max(case when attribute_code = 'deposit_paid' then value = 'yes' end)             as is_deposit_paid,
    max(_loaded_at)                                                                   as _loaded_at
from ranked
where row_rank = 1
group by client_code, order_id
