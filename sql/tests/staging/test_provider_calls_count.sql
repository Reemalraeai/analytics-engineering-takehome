-- Test: stg_provider_calls has exactly raw rows minus the 2,159 exact duplicates (#18),
-- and one row per call ID (also covered by test_primary_keys).
SELECT raw_rows, staged_rows, distinct_call_ids, raw_rows - 2159 AS expected_rows
FROM (
    SELECT (SELECT count(*) FROM raw.provider_calls) AS raw_rows,
           (SELECT count(*) FROM staging.stg_provider_calls) AS staged_rows,
           (SELECT count(DISTINCT call_id) FROM staging.stg_provider_calls) AS distinct_call_ids
) c
WHERE staged_rows <> raw_rows - 2159
   OR distinct_call_ids <> staged_rows;
