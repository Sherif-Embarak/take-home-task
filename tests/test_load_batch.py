"""Tests for the batch loader (D17, D18). Run from the repo root: .venv/bin/python -m pytest tests

Each test copies data/batch_1 into a temporary folder, changes one thing and loads it into a temporary database.
"""
import shutil

import duckdb
import pytest

from ingestion.load_batch import load_batch


@pytest.fixture
def batch(tmp_path):
    shutil.copytree("data/batch_1", tmp_path / "batch_1")
    return tmp_path / "batch_1"


@pytest.fixture
def db(tmp_path):
    return str(tmp_path / "test.duckdb")


def query(db, sql):
    con = duckdb.connect(db, read_only=True)
    rows = con.sql(sql).fetchall()
    con.close()
    return rows


def assert_rejected(batch, db):
    with pytest.raises(SystemExit):
        load_batch(batch, db)
    assert not (batch.parent / "test.duckdb").exists(), "nothing may be written for a rejected batch"


def test_reload_gives_same_rows(batch, db):
    load_batch(batch, db)
    first = query(db, "select count(*) from raw.orders")
    load_batch(batch, db)
    assert query(db, "select count(*) from raw.orders") == first


def test_missing_file_rejects_batch(batch, db):
    (batch / "customers.csv").unlink()
    assert_rejected(batch, db)


def test_missing_column_rejects_batch(batch, db):
    (batch / "orders.csv").write_text("order_id,client_code\n10001,BRANDA\n")
    assert_rejected(batch, db)


def test_wrong_number_of_fields_rejects_batch(batch, db):
    (batch / "order_attributes.csv").write_text("client_code,order_id,attribute_code,value\nBRANDA,10001,finance_type\n")
    assert_rejected(batch, db)


def test_extra_column_is_ignored(batch, db):
    (batch / "order_attributes.csv").write_text("client_code,order_id,attribute_code,value,extra\nBRANDA,10001,finance_type,cash,x\n")
    load_batch(batch, db)
    assert query(db, "select value from raw.order_attributes") == [("cash",)]


def test_quoted_comma_and_line_break_are_kept(batch, db):
    (batch / "order_attributes.csv").write_text('client_code,order_id,attribute_code,value\nBRANDA,10001,finance_type,"a, b\nc"\n')
    load_batch(batch, db)
    assert query(db, "select value from raw.order_attributes") == [("a, b\nc",)]


def test_file_not_utf8_rejects_batch(batch, db):
    (batch / "customers.csv").write_bytes("client_code,customer_id\nBRANDA,caf\xe9\n".encode("latin-1"))
    assert_rejected(batch, db)
