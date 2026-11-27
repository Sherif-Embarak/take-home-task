"""Tests for the batch loader (D17, D18).

Run from the repo root: .venv/bin/python -m unittest -b tests/test_load_batch.py
(-b hides the loader's printed output for tests that pass)
Each test copies data/batch_1 into a temporary folder, breaks one thing and loads it into a temporary database.
"""
import shutil
import tempfile
import unittest
from pathlib import Path

import duckdb

from ingestion.load_batch import load_batch


class LoadBatchTest(unittest.TestCase):

    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp())
        self.batch = self.tmp / "batch_1"
        shutil.copytree("data/batch_1", self.batch)
        self.db = str(self.tmp / "test.duckdb")

    def tearDown(self):
        shutil.rmtree(self.tmp)

    def count(self, table):
        con = duckdb.connect(self.db, read_only=True)
        rows = con.sql(f"select count(*) from raw.{table}").fetchall()[0][0]
        con.close()
        return rows

    def write(self, file, text):
        (self.batch / file).write_text(text)

    def assert_rejected(self):
        with self.assertRaises(SystemExit):
            load_batch(self.batch, self.db)
        self.assertFalse(Path(self.db).exists(), "nothing may be written for a rejected batch")

    def test_load_and_reload_give_same_rows(self):
        load_batch(self.batch, self.db)
        first = self.count("orders")
        load_batch(self.batch, self.db)
        self.assertEqual(self.count("orders"), first)

    def test_missing_file_rejects_batch(self):
        (self.batch / "customers.csv").unlink()
        self.assert_rejected()

    def test_missing_column_rejects_batch(self):
        self.write("orders.csv", "order_id,client_code\n10001,BRANDA\n")
        self.assert_rejected()

    def test_wrong_number_of_fields_rejects_batch(self):
        self.write("order_attributes.csv",
                   "client_code,order_id,attribute_code,value\nBRANDA,10001,finance_type\n")
        self.assert_rejected()

    def test_extra_column_is_ignored(self):
        self.write("order_attributes.csv",
                   "client_code,order_id,attribute_code,value,extra\nBRANDA,10001,finance_type,cash,x\n")
        load_batch(self.batch, self.db)
        self.assertEqual(self.count("order_attributes"), 1)

    def test_quoted_comma_and_line_break_are_kept(self):
        self.write("order_attributes.csv",
                   'client_code,order_id,attribute_code,value\nBRANDA,10001,finance_type,"a, b\nc"\n')
        load_batch(self.batch, self.db)
        con = duckdb.connect(self.db, read_only=True)
        value = con.sql("select value from raw.order_attributes").fetchall()[0][0]
        con.close()
        self.assertEqual(value, "a, b\nc")


if __name__ == "__main__":
    unittest.main()
