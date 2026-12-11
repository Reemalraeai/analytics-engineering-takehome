"""Marts step: rebuild schema `marts` from staging and people, then test it.

The SQL lives in sql/marts/ (shared models 01-05, then one file per question, q1 to q7)
and sql/tests/marts/ (one test per file). Same pattern as the staging step: every file
runs in order inside one transaction, so a failing file or test leaves the previous
marts untouched.
"""
import os

import psycopg
from psycopg import sql

from pipeline.load_raw import DEFAULT_DATABASE_URL


def run(project_root):
    """Rebuild schema marts, run the tests, and print a row count per table."""
    url = os.environ.get("DATABASE_URL", DEFAULT_DATABASE_URL)

    # Sorted so the files always run in the same order. The number prefixes put the
    # shared models (01-05) before the question tables (10-70) that read them.
    model_files = sorted((project_root / "sql" / "marts").glob("*.sql"))
    test_files = sorted((project_root / "sql" / "tests" / "marts").glob("*.sql"))

    with psycopg.connect(url, autocommit=True) as conn:
        # One transaction for the drop, every table and every test: if any of them
        # fails, Postgres rolls it all back and the previous marts schema stays.
        with conn.transaction(), conn.cursor() as cur:
            # Same as staging: months, weeks and dates are cut in UTC.
            cur.execute("SET LOCAL TIME ZONE 'UTC'")

            # Rebuild from nothing so running the build twice gives the same result.
            cur.execute("DROP SCHEMA IF EXISTS marts CASCADE")
            cur.execute("CREATE SCHEMA marts")

            for path in model_files:
                cur.execute(path.read_text(encoding="utf-8"))

            # A failed test rolls back the whole marts build instead of leaving bad tables.
            for path in test_files:
                run_test(cur, path)

            counts = count_rows(cur)

    for table, count in counts.items():
        print(f"  marts.{table:<30} {count:>9,} rows")
    print(f"  {len(test_files)} marts tests passed")


def run_test(cur, path):
    """Run one test query. Rows returned are rule violations, so any row fails the build."""
    cur.execute(path.read_text(encoding="utf-8"))
    bad_rows = cur.fetchall()
    if bad_rows:
        columns = [d.name for d in cur.description]
        shown = "\n".join(f"    {dict(zip(columns, row))}" for row in bad_rows[:5])
        raise RuntimeError(
            f"marts test {path.stem} failed: {len(bad_rows)} bad row(s). First 5:\n{shown}"
        )


def count_rows(cur):
    """Row count per marts table, in name order."""
    tables = [
        row[0]
        for row in cur.execute(
            "SELECT table_name FROM information_schema.tables "
            "WHERE table_schema = 'marts' ORDER BY table_name"
        )
    ]
    return {
        table: cur.execute(
            sql.SQL("SELECT count(*) FROM {}").format(sql.Identifier("marts", table))
        ).fetchone()[0]
        for table in tables
    }
