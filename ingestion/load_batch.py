"""Load one batch folder into the raw schema of the DuckDB warehouse.

Usage: .venv/bin/python -m ingestion.load_batch data/batch_1 [--db path]
(the database defaults to $DUCKDB_PATH, the same setting dbt uses, else warehouse/rockar.duckdb)

- Checks every file first. A missing file, missing column or broken row rejects
  the whole batch, and nothing is written (D17).
- Values are stored as text, exactly as in the file. Types are applied in dbt staging.
- Reloading a batch deletes its old rows and inserts them again, in one transaction.
"""
import argparse
import csv
import hashlib
import os
from datetime import datetime, timezone
from pathlib import Path

import duckdb

# Expected columns per file (from data/DATA_DICTIONARY.csv)
COLUMNS = {
    "orders": ["order_id", "client_code", "customer_id", "order_ref", "status",
               "total_price", "currency", "created_at", "updated_at", "deleted_at"],
    "order_status_history": ["event_id", "client_code", "order_id", "status",
                             "event_time", "inserted_at"],
    "order_attributes": ["client_code", "order_id", "attribute_code", "value"],
    "customers": ["client_code", "customer_id", "email", "first_name", "postcode",
                  "marketing_opt_in", "updated_at"],
}


def read_csv_file(path, columns):
    """Return the rows of one CSV as lists of values (plus their line number)."""
    if not path.is_file():
        raise SystemExit(f"BATCH REJECTED: missing file {path}")
    try:
        path.read_text(encoding="utf-8-sig")
    except UnicodeDecodeError:
        raise SystemExit(f"BATCH REJECTED: {path.name} is not UTF-8")

    # newline="" lets the csv module handle \r\n endings and quoted line breaks
    with open(path, newline="", encoding="utf-8-sig") as f:
        reader = csv.DictReader(f)
        missing = [c for c in columns if c not in (reader.fieldnames or [])]
        if missing:
            raise SystemExit(f"BATCH REJECTED: {path.name} is missing columns {missing}")

        rows = []
        for row in reader:
            # DictReader stores extra values under None, and missing values as None
            if None in row or None in row.values():
                raise SystemExit(f"BATCH REJECTED: {path.name} line {reader.line_num} "
                                 "has the wrong number of fields")
            rows.append([row[c] for c in columns] + [reader.line_num])
    return rows


def load_batch(batch_dir, db_path):
    batch_id = batch_dir.name
    loaded_at = datetime.now(timezone.utc)

    # 1. Read and check all files before touching the warehouse
    data = {table: read_csv_file(batch_dir / f"{table}.csv", cols)
            for table, cols in COLUMNS.items()}

    # 2. Write everything in one transaction (if anything fails, nothing is committed)
    con = duckdb.connect(db_path)
    con.execute("create schema if not exists raw")
    con.execute("""create table if not exists raw._load_log (
        batch_id varchar, source_table varchar, row_count integer,
        file_sha256 varchar, loaded_at timestamptz)""")
    con.begin()

    for table, cols in COLUMNS.items():
        con.execute(f"""create table if not exists raw.{table} (
            {", ".join(c + " varchar" for c in cols)},
            _source_row_number integer, _batch_id varchar,
            _source_file varchar, _loaded_at timestamptz)""")

        con.execute(f"delete from raw.{table} where _batch_id = ?", [batch_id])
        rows = [r + [batch_id, f"{table}.csv", loaded_at] for r in data[table]]
        if rows:
            placeholders = ", ".join(["?"] * len(rows[0]))
            con.executemany(f"insert into raw.{table} values ({placeholders})", rows)

        sha256 = hashlib.sha256((batch_dir / f"{table}.csv").read_bytes()).hexdigest()
        con.execute("insert into raw._load_log values (?, ?, ?, ?, ?)",
                    [batch_id, table, len(rows), sha256, loaded_at])
        print(f"  raw.{table}: {len(rows)} rows")

    con.commit()
    con.close()
    print(f"Loaded batch '{batch_id}' into {db_path}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("batch_dir", type=Path, help="folder with the four batch CSV files")
    parser.add_argument("--db", default=os.environ.get("DUCKDB_PATH", "warehouse/rockar.duckdb"))
    args = parser.parse_args()
    load_batch(args.batch_dir, args.db)
