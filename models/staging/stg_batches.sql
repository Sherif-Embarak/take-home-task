-- One row per batch with the time it was FIRST loaded. This is the batch order (D26):
-- reloading a batch writes new rows with a new _loaded_at, but keeps its place here.
select
    batch_id,
    min(loaded_at) as first_loaded_at
from {{ source('raw', '_load_log') }}
group by batch_id
