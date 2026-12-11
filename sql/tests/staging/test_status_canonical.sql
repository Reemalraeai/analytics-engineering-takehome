-- Test: every run status is one of the canonical values (#7, #8, #9).
-- Returns runs whose raw status didn't map.
SELECT run_id, status, status_raw
FROM staging.stg_enrich_runs
WHERE status IS NULL
   OR status NOT IN ('succeeded', 'failed', 'cancelled', 'abandoned', 'running');
