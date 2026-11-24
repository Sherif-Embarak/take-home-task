"""Profile raw batch extracts before modelling.

Usage: .venv/bin/python artifacts/profiling/profile_batches.py [data_dir]
Reads every data_dir/batch_*/<table>.csv as text (no type inference) into an
in-memory DuckDB and prints one result per check. Never touches the warehouse.
"""
import sys
import duckdb

data_dir = sys.argv[1] if len(sys.argv) > 1 else "data"
con = duckdb.connect()
for t in ["orders", "order_status_history", "order_attributes", "customers"]:
    con.execute(f"""
        create view {t} as
        select regexp_extract(filename, 'batch_([^/]+)', 1) as batch, * exclude (filename)
        from read_csv('{data_dir}/batch_*/{t}.csv', all_varchar = true, filename = true)
    """)
# latest version of each order / distinct events, for cross-table checks
con.execute("create view o as select distinct on (client_code, order_id) * from orders order by client_code, order_id, batch desc")
con.execute("create view h as select distinct * from order_status_history")

CHECKS = {
    "Row counts per batch": """
        select 'orders' t, batch, count(*) n from orders group by all
        union all select 'order_status_history', batch, count(*) from order_status_history group by all
        union all select 'order_attributes', batch, count(*) from order_attributes group by all
        union all select 'customers', batch, count(*) from customers group by all order by 1, 2""",
    "Exact duplicate rows within a batch": """
        select 'orders' t, batch, order_id id, count(*) n from orders group by all having count(*) > 1
        union all select 'events', batch, event_id, count(*) from order_status_history group by all having count(*) > 1""",
    "Orders: same key, different content within a batch": """
        select batch, client_code, order_id, count(*) n from orders
        group by all having count(*) > 1 and count(distinct (status, total_price, updated_at, deleted_at)) > 1""",
    "Orders present in more than one batch": """
        select client_code, order_id, list(batch order by batch) batches, list(status order by batch) statuses,
               list(deleted_at order by batch) deleted_at
        from (select distinct * from orders) group by all having count(*) > 1""",
    "Order status values": "select status, count(*) from orders group by 1 order by 1",
    "Event status values": "select status, count(*) from h group by 1 order by 1",
    "Currency by client": "select client_code, currency, count(*) from orders group by all",
    "Timestamp formats by client": """
        select 'orders.updated_at' col, client_code, regexp_replace(updated_at, '\\d', '9', 'g') fmt, count(*) from orders group by all
        union all select 'events.event_time', client_code, regexp_replace(event_time, '\\d', '9', 'g'), count(*) from h group by all
        union all select 'customers.updated_at', client_code, regexp_replace(updated_at, '\\d', '9', 'g'), count(*) from customers group by all
        order by 1, 2""",
    "UTC offsets used": "select client_code, right(updated_at, 6) utc_offset, min(updated_at), max(updated_at) from customers where updated_at like '%+%' group by all",
    "Soft-deleted orders": "select batch, client_code, order_id, status, deleted_at from orders where deleted_at is not null",
    "Events for unknown orders": "select * from h anti join o using (client_code, order_id)",
    "Orders without events": "select client_code, order_id, status from o anti join h using (client_code, order_id)",
    "Events inserted after event_time (late arriving)": """
        select batch, event_id, client_code, order_id, status, event_time, inserted_at
        from h where inserted_at::timestamptz <> event_time::timestamptz""",
    "Latest event disagrees with orders.status": """
        with l as (select distinct on (client_code, order_id) client_code, order_id, status ev_status
                   from h order by client_code, order_id, event_time::timestamptz desc, event_id::int desc)
        select o.client_code, o.order_id, o.status, l.ev_status from o join l using (client_code, order_id)
        where lower(o.status) <> lower(l.ev_status)""",
    "Status paths": """
        select path, count(*) n from (select list(lower(status) order by event_time::timestamptz, event_id::int) path
        from h group by client_code, order_id) group by 1 order by 2 desc""",
    "Orders paid/delivered with no paid event": """
        select client_code, order_id, status from o where lower(status) in ('paid', 'delivered')
        and not exists (select 1 from h where h.client_code = o.client_code and h.order_id = o.order_id and lower(h.status) = 'paid')""",
    "Attribute codes and values": "select attribute_code, value, count(*) from order_attributes group by all order by 1, 2",
    "Orders without exactly one finance_type": """
        select o.client_code, o.order_id, count(a.value) n, list(a.value) vals from o
        left join order_attributes a on a.client_code = o.client_code and a.order_id = o.order_id and a.attribute_code = 'finance_type'
        group by all having count(a.value) <> 1""",
    "Attribute delivery: orders in each batch's orders file vs its attributes file (F8)": """
        with ob as (select distinct batch, client_code, order_id from orders),
             ab as (select distinct batch, client_code, order_id from order_attributes),
             first_seen as (select client_code, order_id, min(batch) first_batch from ob group by all)
        select ob.batch, case when ob.batch = f.first_batch then 'new order' else 'changed order' end kind,
               count(*) orders, count(ab.order_id) with_attributes
        from ob join first_seen f using (client_code, order_id)
        left join ab using (batch, client_code, order_id) group by all order by 1, 2""",
    "Attributes arrive in the same batch as the order's created event (F8 pattern)": """
        with cr as (select distinct batch, client_code, order_id from h where lower(status) = 'created'),
             ab as (select distinct batch, client_code, order_id from order_attributes)
        select batch,
               (select count(*) from cr where cr.batch = b.batch) created_orders,
               (select count(*) from ab where ab.batch = b.batch) orders_with_attributes,
               (select count(*) from (select client_code, order_id from cr where cr.batch = b.batch
                                      except select client_code, order_id from ab where ab.batch = b.batch)) created_without_attributes,
               (select count(*) from (select client_code, order_id from ab where ab.batch = b.batch
                                      except select client_code, order_id from cr where cr.batch = b.batch)) attributes_without_created
        from (select distinct batch from orders) b order by 1""",
    "Attribute code sets per order": """
        select codes, count(*) orders from (select client_code, order_id, list(distinct attribute_code order by attribute_code) codes
        from order_attributes group by all) group by 1""",
    "Attributes for unknown orders": "select distinct client_code, order_id from order_attributes anti join o using (client_code, order_id)",
    "Customers in more than one batch": """
        select client_code, customer_id, list(batch) batches, list(marketing_opt_in) opt_in, list(updated_at) updated_at
        from customers group by all having count(*) > 1""",
    "Customer ids shared across clients": "select customer_id, list(distinct client_code) from customers group by 1 having count(distinct client_code) > 1",
    "Orders whose customer is missing": "select o.client_code, o.order_id, o.customer_id from o anti join customers using (client_code, customer_id)",
}

for title, sql in CHECKS.items():
    print(f"\n## {title}")
    con.sql(sql).show(max_width=200)
