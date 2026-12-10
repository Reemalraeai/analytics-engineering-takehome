"""Raw load step: copy every source file into the Postgres schema `raw`, unchanged.

No cleaning happens here. Every value is stored exactly as it appears in the
file, so the staging layer can always be checked against the original data.
"""
import csv
import json
import os

import psycopg
from psycopg import sql
from psycopg.conninfo import conninfo_to_dict, make_conninfo

DEFAULT_DATABASE_URL = "dbname=reem_hyreflow_takehome"

# Added to every table so each row can be traced back to its file and row.
LINEAGE_COLUMNS = ["_source_file", "_line_no"]


def run(project_root):
    """Rebuild schema raw from project_root/raw and print a row count per table."""
    url = os.environ.get("DATABASE_URL", DEFAULT_DATABASE_URL)
    ensure_database(url)
    tables = plan_tables(project_root)

    # autocommit=True means psycopg sends nothing behind our back; the one
    # explicit transaction below is the only transaction this step uses.
    with psycopg.connect(url, autocommit=True) as conn:
        # One transaction for the drop, the create and every load: if anything
        # fails, Postgres rolls it all back and the previous raw schema is
        # left untouched. (In Postgres, DROP and CREATE can be rolled back.)
        with conn.transaction(), conn.cursor() as cur:
            # Drop and recreate so every run starts from nothing; this is what
            # makes running the build twice give exactly the same result.
            cur.execute("DROP SCHEMA IF EXISTS raw CASCADE")
            cur.execute("CREATE SCHEMA raw")

            for table, kind, paths in tables:
                if kind == "csv":
                    load_csv(cur, project_root, paths[0], table)
                else:
                    load_jsonl(cur, project_root, paths, table)

            # Inside the transaction on purpose: a failed check rolls back
            # the whole load instead of leaving bad tables behind.
            counts = check_row_counts(cur, tables)

    for table, count in counts.items():
        print(f"  raw.{table:<24} {count:>9,} rows")


def ensure_database(url):
    """Create the target database if it does not exist yet. Never drops it."""
    dbname = conninfo_to_dict(url).get("dbname")
    if not dbname:
        raise ValueError("DATABASE_URL must name a database, e.g. dbname=reem_hyreflow_takehome")

    # We cannot connect to a database that does not exist, so connect to the
    # built-in "postgres" database with the same host and user instead.
    # CREATE DATABASE cannot run inside a transaction, hence autocommit.
    admin_url = make_conninfo(url, dbname="postgres")
    with psycopg.connect(admin_url, autocommit=True) as conn:
        exists = conn.execute(
            "SELECT 1 FROM pg_database WHERE datname = %s", (dbname,)
        ).fetchone()
        if not exists:
            conn.execute(sql.SQL("CREATE DATABASE {}").format(sql.Identifier(dbname)))
            print(f"  created database {dbname}")


def plan_tables(project_root):
    """List (table name, file kind, source paths) for every table to build."""
    raw_dir = project_root / "raw"
    tables = []

    # Sorted so the load order (and so the output) is the same on every run
    # and every machine.
    for path in sorted(raw_dir.rglob("*.csv")):
        tables.append((path.stem, "csv", [path]))

    tables.append(("vendor_people", "jsonl", [raw_dir / "people" / "vendor_people.jsonl"]))

    # The provider calls are split into one file per day, but they are one
    # dataset, so they go into one table.
    provider_call_files = sorted((raw_dir / "provider_calls").glob("*.jsonl"))
    if not provider_call_files:
        raise FileNotFoundError(f"no .jsonl files in {raw_dir / 'provider_calls'}")
    tables.append(("provider_calls", "jsonl", provider_call_files))

    # Two files with the same name in different folders would map to the same
    # table; stop rather than silently mixing or overwriting them.
    names = [table for table, _, _ in tables]
    duplicates = sorted({name for name in names if names.count(name) > 1})
    if duplicates:
        raise ValueError(f"more than one source file maps to table(s): {', '.join(duplicates)}")

    return tables


def load_csv(cur, project_root, path, table):
    """Load one CSV into raw.<table>: every column TEXT, values unchanged."""
    source_file = relative_path(project_root, path)

    # newline="" lets the csv module handle line breaks itself, which is
    # required for quoted values that contain a line break.
    with open(path, encoding="utf-8", newline="") as f:
        reader = csv.reader(f)
        header = next(reader, None)
        if header is None:
            raise ValueError(f"{source_file} is empty: no header row")

        # Our lineage columns must not overwrite a real column of the same name.
        clashes = [c for c in header if c in LINEAGE_COLUMNS]
        if clashes:
            raise ValueError(f"{source_file} has column(s) {clashes} that clash with lineage columns")

        # Every column is TEXT: converting types is a cleaning decision, and
        # TEXT accepts any value, so nothing can fail or change on load.
        # sql.Identifier quotes the names, so a header can never act as SQL.
        target = sql.Identifier("raw", table)
        column_defs = [sql.SQL("{} TEXT").format(sql.Identifier(c)) for c in header]
        cur.execute(
            sql.SQL("CREATE TABLE {} ({}, _source_file TEXT, _line_no INT)").format(
                target, sql.SQL(", ").join(column_defs)
            )
        )

        # COPY streams all rows in one command, far faster than one INSERT
        # per row. Columns are named so the order can never be mixed up.
        all_columns = sql.SQL(", ").join(sql.Identifier(c) for c in header + LINEAGE_COLUMNS)
        with cur.copy(sql.SQL("COPY {} ({}) FROM STDIN").format(target, all_columns)) as copy:
            # _line_no counts data rows (first row after the header = 1), not
            # physical lines, so it still points at the right record if a
            # quoted value ever spans several lines.
            for line_no, row in enumerate(reader, start=1):
                # A row with the wrong number of values cannot be lined up
                # with the header without guessing, so stop instead of fixing.
                if len(row) != len(header):
                    raise ValueError(
                        f"{source_file} data row {line_no}: expected {len(header)} values, got {len(row)}"
                    )
                # csv gives empty cells as "", which load as '' (not NULL);
                # deciding what a blank means is left to staging.
                copy.write_row(row + [source_file, line_no])


def load_jsonl(cur, project_root, paths, table):
    """Load one or more JSONL files into raw.<table>, one JSONB payload per line."""
    target = sql.Identifier("raw", table)

    # The JSON is kept whole in one JSONB column rather than unpacked, so no
    # field is lost or reshaped before staging decides what it needs.
    cur.execute(
        sql.SQL("CREATE TABLE {} (payload JSONB, _source_file TEXT, _line_no INT)").format(target)
    )

    with cur.copy(sql.SQL("COPY {} (payload, _source_file, _line_no) FROM STDIN").format(target)) as copy:
        for path in paths:
            source_file = relative_path(project_root, path)
            with open(path, encoding="utf-8") as f:
                # _line_no restarts at 1 in each file, so together with
                # _source_file it points at the exact line.
                for line_no, line in enumerate(f, start=1):
                    # Check in Python first so the error names the file and
                    # line; Postgres would only say the COPY failed.
                    try:
                        json.loads(line)
                    except json.JSONDecodeError as e:
                        raise ValueError(f"{source_file} line {line_no}: invalid JSON ({e.msg})") from None
                    # Send the original text, not Python's re-encoding of it,
                    # so Postgres parses exactly what is in the file.
                    copy.write_row([line.rstrip("\n"), source_file, line_no])


def check_row_counts(cur, tables):
    """Compare each table's row count with its source files. Returns the counts."""
    counts = {}
    for table, kind, paths in tables:
        # The files are counted again here, separately from the loaders, so
        # this checks the loaders rather than repeating their own count.
        expected = sum(count_source_rows(path, kind) for path in paths)
        actual = cur.execute(
            sql.SQL("SELECT count(*) FROM {}").format(sql.Identifier("raw", table))
        ).fetchone()[0]
        if actual != expected:
            raise RuntimeError(f"raw.{table}: {actual} rows in Postgres, {expected} rows in source file(s)")
        counts[table] = actual
    return counts


def count_source_rows(path, kind):
    """Number of data rows in one file: CSV records minus the header, or JSONL lines."""
    if kind == "csv":
        # Counted with the csv module, not by counting lines, because one
        # quoted CSV value can span several lines.
        with open(path, encoding="utf-8", newline="") as f:
            return sum(1 for _ in csv.reader(f)) - 1
    with open(path, encoding="utf-8") as f:
        return sum(1 for _ in f)


def relative_path(project_root, path):
    """Path from the project root with forward slashes, e.g. raw/billing/invoices.csv."""
    return path.relative_to(project_root).as_posix()
