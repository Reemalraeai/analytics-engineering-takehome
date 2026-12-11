"""Staging step: rebuild schema `staging` from `raw` with every data fix applied, then test it.

The SQL lives in sql/staging/ (one file per table) and sql/tests/staging/ (one
test per file). This module only runs those files in order, inside one
transaction, so a failing file or test leaves the previous staging untouched.
"""
import os

import psycopg
from psycopg import sql

from pipeline.load_raw import DEFAULT_DATABASE_URL


def run(project_root):
    """Rebuild schema staging, run the tests, and print a row count per table."""
    url = os.environ.get("DATABASE_URL", DEFAULT_DATABASE_URL)

    # Sorted so the files always run in the same order. The number prefixes
    # (00_, 01_, ...) put each table after the tables it reads from.
    model_files = sorted((project_root / "sql" / "staging").glob("*.sql"))
    test_files = sorted((project_root / "sql" / "tests" / "staging").glob("*.sql"))

    with psycopg.connect(url, autocommit=True) as conn:
        # One transaction for the drop, every table and every test: if any of
        # them fails, Postgres rolls it all back and the previous staging
        # schema is left as it was.
        with conn.transaction(), conn.cursor() as cur:
            # Timestamps without an offset are UTC (DATA.md). Setting the session
            # time zone makes every ::timestamptz cast and date cut use UTC,
            # whatever the server's default is.
            cur.execute("SET LOCAL TIME ZONE 'UTC'")

            # Rebuild from nothing so running the build twice gives the same result.
            cur.execute("DROP SCHEMA IF EXISTS staging CASCADE")
            cur.execute("CREATE SCHEMA staging")

            for path in model_files:
                # Each file can hold several statements; with no parameters,
                # psycopg sends the whole file in one go.
                cur.execute(path.read_text(encoding="utf-8"))

            # Tests run inside the same transaction on purpose: a failed test
            # rolls back the whole staging build instead of leaving bad tables.
            for path in test_files:
                run_test(cur, path)

            counts = count_rows(cur)

    for table, count in counts.items():
        print(f"  staging.{table:<28} {count:>9,} rows")
    print(f"  {len(test_files)} staging tests passed")


def run_test(cur, path):
    """Run one test query. Rows returned are rule violations, so any row fails the build."""
    cur.execute(path.read_text(encoding="utf-8"))
    bad_rows = cur.fetchall()
    if bad_rows:
        columns = [d.name for d in cur.description]
        shown = "\n".join(f"    {dict(zip(columns, row))}" for row in bad_rows[:5])
        raise RuntimeError(
            f"staging test {path.stem} failed: {len(bad_rows)} bad row(s). First 5:\n{shown}"
        )


def count_rows(cur):
    """Row count per staging table, in name order."""
    tables = [
        row[0]
        for row in cur.execute(
            "SELECT table_name FROM information_schema.tables "
            "WHERE table_schema = 'staging' ORDER BY table_name"
        )
    ]
    return {
        table: cur.execute(
            sql.SQL("SELECT count(*) FROM {}").format(sql.Identifier("staging", table))
        ).fetchone()[0]
        for table in tables
    }
