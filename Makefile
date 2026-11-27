# One command per job. Run from the repo root.
# The database is warehouse/rockar.duckdb, or $$DUCKDB_PATH if set (used by both the loader and dbt).

PYTHON = .venv/bin/python
DBT    = .venv/bin/dbt

# Create the virtual environment and install the pinned packages
setup:
	python3 -c 'import sys; sys.exit(0 if sys.version_info >= (3, 11) else "Python 3.11 or newer is needed (python3 is " + sys.version.split()[0] + ")")'
	python3 -m venv .venv
	$(PYTHON) -m pip install -r requirements.txt

# Load one batch folder, then rebuild and test all models:  make load BATCH=data/batch_3
load:
	@test -n "$(BATCH)" || (echo "Usage: make load BATCH=<batch folder>"; exit 1)
	$(PYTHON) -m ingestion.load_batch "$(BATCH)"
	$(DBT) build --profiles-dir .

# CSV exports of both marts after batches 1 and 2, built in a fresh database (target/export.duckdb)
export:
	rm -f target/export.duckdb
	DUCKDB_PATH=target/export.duckdb $(MAKE) load BATCH=data/batch_1
	DUCKDB_PATH=target/export.duckdb $(MAKE) load BATCH=data/batch_2
	mkdir -p exports
	DUCKDB_PATH=target/export.duckdb $(PYTHON) scripts/export_csv.py

# Loader tests, then the full regression (uses its own database in target/regression/)
test:
	$(PYTHON) -m pytest -q tests
	scripts/regression_test.sh

.PHONY: setup load export test
