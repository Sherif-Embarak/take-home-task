"""Write the two marts to exports/ as CSV. Run by `make export` (D29).

_loaded_at is left out: it is a load time, different on every run, not a business column.
Timestamps are written in UTC.
"""
import os

import duckdb

con = duckdb.connect(os.environ.get("DUCKDB_PATH", "warehouse/rockar.duckdb"), read_only=True)
con.execute("set timezone = 'UTC'")
con.sql("select * exclude (_loaded_at) from marts.fct_orders order by client_code, order_id") \
   .write_csv("exports/fct_orders.csv")
con.sql("select * exclude (_loaded_at) from marts.fct_order_status_history order by client_code, order_id, valid_from") \
   .write_csv("exports/fct_order_status_history.csv")
con.close()
print("Wrote exports/fct_orders.csv and exports/fct_order_status_history.csv")
