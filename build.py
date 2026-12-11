"""Rebuild the whole analytics database from the files in raw/.

Run with: python build.py
"""
import time
from pathlib import Path

# Python puts this script's folder on the import path, so this import works
# no matter which folder build.py is run from.
from pipeline import build_charts, build_marts, build_staging, load_raw, merge_people

# All file paths are resolved from here, not from the current working
# directory, so "python build.py" gives the same result from any folder.
PROJECT_ROOT = Path(__file__).resolve().parent

# The steps run in this order. Later steps (staging, marts) read what earlier
# steps built, so new steps are appended to the end of this list.
STEPS = [
    ("raw", load_raw.run),
    ("staging", build_staging.run),
    ("people", merge_people.run),
    ("marts", build_marts.run),
    ("charts", build_charts.run),
]


def main():
    start = time.perf_counter()
    for name, step in STEPS:
        print(f"== step: {name}")
        step(PROJECT_ROOT)
    print(f"Total time: {time.perf_counter() - start:.1f}s")


if __name__ == "__main__":
    main()
