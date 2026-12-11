-- Test: counts found in profiling (docs/data_problems.md) come out the same in staging.
-- If one changes, either a fix is wrong or the raw data changed.
WITH checks AS (
    SELECT 'abandoned runs (#9)' AS check_name, 124 AS expected,
           (SELECT count(*) FROM staging.stg_enrich_runs WHERE status = 'abandoned') AS actual
    UNION ALL
    SELECT 'free repeats', 1288,
           (SELECT count(*) FROM staging.stg_enrich_runs WHERE is_free_repeat)
    UNION ALL
    SELECT 'internal workspaces (#3)', 3,
           (SELECT count(*) FROM staging.stg_workspaces WHERE is_internal)
    UNION ALL
    SELECT 'clock_skew runs (#10)', 117,
           (SELECT count(*) FROM staging.stg_enrich_runs WHERE clock_skew)
    UNION ALL
    SELECT 'runs next to missing calls (#19)', 46,
           (SELECT count(*) FROM staging.stg_enrich_runs WHERE has_call_gap)
)
SELECT check_name, expected, actual
FROM checks
WHERE actual <> expected;
