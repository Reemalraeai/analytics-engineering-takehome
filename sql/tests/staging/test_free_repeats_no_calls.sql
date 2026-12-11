-- Test: a run is a free repeat exactly when it made no provider calls (DATA.md: free
-- repeats make no provider calls). Profiling found the two sets identical (1,288 runs).
-- The runs with calls are collected once and joined, instead of searching the
-- 271,010 calls once per run.
WITH runs_with_calls AS (
    SELECT DISTINCT run_id FROM staging.stg_provider_calls
)
SELECT r.run_id, r.is_free_repeat, (c.run_id IS NOT NULL) AS has_calls
FROM staging.stg_enrich_runs r
LEFT JOIN runs_with_calls c ON c.run_id = r.run_id
WHERE r.is_free_repeat = (c.run_id IS NOT NULL);
