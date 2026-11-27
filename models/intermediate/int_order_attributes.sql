-- One row per order with its attributes as columns (D8, D13, D26).
-- Each attribute takes its value from the latest batch that sent it (batch order = first load, D26).
-- Different values for the same attribute in one batch is a conflict: row order in the file means
-- nothing, so those rows are held back and the attribute keeps its value from an earlier batch
-- (null if there is none). has_attribute_conflict marks it.
with per_batch as (
    select
        a.client_code,
        a.order_id,
        a.attribute_code,
        b.first_loaded_at,
        min(a.value)                     as value,
        count(distinct a.value) > 1      as is_conflict
    from {{ ref('stg_order_attributes') }} as a
    inner join {{ ref('stg_batches') }} as b on b.batch_id = a._batch_id
    where a._issue is null
    group by a.client_code, a.order_id, a.attribute_code, b.first_loaded_at
),

per_attribute as (
    select
        client_code,
        order_id,
        attribute_code,
        arg_max(value, first_loaded_at) filter (where not is_conflict) as value,       -- latest clean value
        arg_max(is_conflict, first_loaded_at)                         as is_conflict  -- latest batch had a conflict
    from per_batch
    group by client_code, order_id, attribute_code
)

select
    client_code,
    order_id,
    max(case when attribute_code = 'finance_type' then value end)            as finance_type,
    max(case when attribute_code = 'part_exchange' then value = 'yes' end)   as has_part_exchange,
    max(case when attribute_code = 'deposit_paid' then value = 'yes' end)    as is_deposit_paid,
    bool_or(is_conflict)                                                     as has_attribute_conflict
from per_attribute
group by client_code, order_id
