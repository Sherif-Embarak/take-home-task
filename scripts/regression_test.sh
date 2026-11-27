#!/bin/bash
# Loads batch 1, batch 2 and the edge-case batch into a fresh test warehouse, then reloads each one.
# After every step it checks:
#   1. incremental result = full refresh (both marts)
#   2. a reload changes nothing (marts equal the state before the reload)
# At the end the marts and data_audit are compared with the expected files in tests/fixtures/expected/.
#
# Usage: scripts/regression_test.sh            (run from the repo root)
#        scripts/regression_test.sh --update   (overwrite the expected files after checking them by hand)

W=target/regression
EXPECTED=tests/fixtures/expected
export DUCKDB_PATH=$W/warehouse.duckdb
rm -rf $W && mkdir -p $W
failed=0

# Writes both marts and the audit to CSV, without _loaded_at (a load time, different on every run)
export_tables() {
    .venv/bin/python - "$1" "$2" <<'EOF'
import sys, duckdb
db, prefix = sys.argv[1], sys.argv[2]
con = duckdb.connect(db, read_only=True)
con.sql("select * exclude (_loaded_at) from marts.fct_orders order by all").write_csv(f"{prefix}_fct_orders.csv")
con.sql("select * exclude (_loaded_at) from marts.fct_order_status_history order by all").write_csv(f"{prefix}_fct_order_status_history.csv")
con.sql("select * from audit.data_audit order by all").write_csv(f"{prefix}_data_audit.csv")
EOF
}

check() {  # check <name> <file a> <file b>
    if cmp -s "$2" "$3"; then echo "  PASS $1"; else echo "  FAIL $1 (diff $2 $3)"; failed=1; fi
}

step=0
previous=""
for batch in data/batch_1 data/batch_2 tests/fixtures/batch_3_edge_cases \
             data/batch_1 data/batch_2 tests/fixtures/batch_3_edge_cases; do
    step=$((step + 1))
    echo "Step $step: load $(basename $batch)"
    .venv/bin/python -m ingestion.load_batch $batch > /dev/null || { echo "  FAIL load"; failed=1; continue; }
    .venv/bin/dbt build --profiles-dir . --quiet > $W/build_$step.log 2>&1 || { echo "  FAIL dbt build, see $W/build_$step.log"; failed=1; }
    export_tables $DUCKDB_PATH $W/incr_$step

    # Same database, rebuilt from scratch
    cp $DUCKDB_PATH $W/full.duckdb
    DUCKDB_PATH=$W/full.duckdb .venv/bin/dbt run --full-refresh --profiles-dir . --quiet > $W/full_$step.log 2>&1 || { echo "  FAIL full refresh, see $W/full_$step.log"; failed=1; }
    export_tables $W/full.duckdb $W/full_$step

    for t in fct_orders fct_order_status_history; do
        check "$t: incremental = full refresh" $W/incr_${step}_$t.csv $W/full_${step}_$t.csv
    done
    if [ $step -gt 3 ]; then   # steps 4-6 are reloads: nothing may change
        for t in fct_orders fct_order_status_history data_audit; do
            check "$t: reload changes nothing" $W/incr_${previous}_$t.csv $W/incr_${step}_$t.csv
        done
    fi
    previous=$step
done

echo "Final state against $EXPECTED/"
for t in fct_orders fct_order_status_history data_audit; do
    if [ "$1" == "--update" ]; then
        mkdir -p $EXPECTED && cp $W/incr_${step}_$t.csv $EXPECTED/$t.csv && echo "  updated $EXPECTED/$t.csv"
    else
        check "$t matches expected" $EXPECTED/$t.csv $W/incr_${step}_$t.csv
    fi
done

[ $failed -eq 0 ] && echo "ALL PASSED" || { echo "SOME CHECKS FAILED"; exit 1; }
