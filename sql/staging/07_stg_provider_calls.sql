-- staging.stg_provider_calls: one row per call to a data provider.
-- Fixes: #13 (two JSON formats), #14 (epoch ms vs ISO), #15 (provider case),
--        #16 (dollars vs cents), #17 (outcome on errors), #18 (duplicate rows).
-- #19 (150 missing calls) can't be fixed here; affected runs are flagged in stg_enrich_runs.
-- Format v1 = files up to 2026-10-19 (keys id, ts, ws, ...);
-- format v2 = files from 2026-10-20 (keys call_id, called_at, workspace_id, ...).

CREATE TABLE staging.stg_provider_calls AS
WITH unified AS (
    -- #13: read the same fact from either format into one set of columns.
    SELECT
        coalesce(payload->>'id', payload->>'call_id') AS call_id,
        CASE WHEN payload ? 'ts' THEN 'v1' ELSE 'v2' END AS format,
        coalesce(payload->>'run', payload->>'run_id') AS run_id,
        coalesce(payload->>'ws', payload->>'workspace_id') AS workspace_id,
        -- #15: v1 writes provider names in upper case.
        lower(payload->>'provider') AS provider,
        payload->>'field' AS field,
        coalesce(payload->>'key', payload->>'key_type') AS key_type,
        coalesce(payload->>'status', payload->>'http_status')::int AS http_status,
        coalesce(payload->>'result', payload->>'outcome') AS outcome_raw,
        coalesce(payload->>'credits', payload->>'credits_charged')::int AS credits,
        CASE
            -- #16: v1 cost is already in dollars; v2 cost is in cents.
            WHEN payload ? 'cost_usd' THEN (payload->>'cost_usd')::numeric
            ELSE (payload->>'vendor_cost_cents')::numeric / 100
        END AS cost_usd,
        coalesce(payload->>'latency', payload->>'latency_ms')::int AS latency_ms,
        CASE
            -- #14: v1 stores epoch milliseconds (UTC); v2 stores ISO text with 'Z'.
            WHEN payload ? 'ts' THEN to_timestamp((payload->>'ts')::bigint / 1000.0)
            ELSE (payload->>'called_at')::timestamptz
        END AS called_at,
        _source_file,
        _line_no
    FROM raw.provider_calls
)
-- #18: one row per call ID. The 2,159 duplicates are exact copies, so keeping the
-- first by file and line loses nothing and makes the choice repeatable.
SELECT DISTINCT ON (call_id)
    call_id,
    format,
    run_id,
    workspace_id,
    provider,
    field,
    key_type,
    http_status,
    -- #17: v1 says 'error' for non-200 calls, v2 leaves it null; use 'error' for both.
    CASE WHEN http_status <> 200 THEN 'error' ELSE outcome_raw END AS outcome,
    credits,
    cost_usd,
    latency_ms,
    called_at,
    _source_file,
    _line_no
FROM unified
ORDER BY call_id, _source_file, _line_no;
