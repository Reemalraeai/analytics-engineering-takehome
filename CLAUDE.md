# CLAUDE.md

## What this is
Hyreflow take-home: a SQL data pipeline over the raw source files in `raw/`.
The task is in `BRIEF.md`; the source data is described in `DATA.md`.

## Pipeline layers
raw → staging → people → marts → charts

- **raw**: source files loaded as-is into schema `raw`, with row-count checks.
- **staging**: cleaned, typed tables, with data quality tests.
- **people**: merged person records built from vendor, CRM and scraped sources.
- **marts**: shared facts and dimensions, then one set of tables per question.
- **charts**: PNG charts drawn from the marts.

`python build.py` rebuilds everything, running each step in its own transaction.

## Where things live
- `pipeline/`: Python steps called by `build.py` (load_raw, build_staging, merge_people, build_marts, build_charts).
- `sql/staging/`: staging SQL, numbered in run order.
- `sql/people/`: people-merge SQL, numbered in run order.
- `sql/marts/`: reporting SQL, shared facts first (0x), then one file per question (10–70).
- `sql/tests/`: data tests.
- `sql/profiling/`: profiling queries for the raw data.
- `docs/decisions.md`: decision log.
- `docs/data_problems.md`: numbered log of data problems.
- `docs/findings.md`: answers to the 7 questions.
- `docs/tests.md`: every test and what it checks.

## Rules
- Read `docs/decisions.md` and `docs/data_problems.md` before changing anything.
- Tag every fix in SQL with the problem number it addresses: `-- #N:`.
- Tests return failing rows; an empty result means the test passed.
- Never run git commands.
- Never run `build.py` unless asked.
- Show a plan before writing any file.
