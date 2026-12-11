-- staging.stg_enrich_runs: one row per enrichment request.
-- Fixes: #7 (status spellings), #8 (error -> failed), #9 (stuck runs -> abandoned),
--        #10 (started before created), #19 (runs next to missing provider calls).
-- Also: free repeats (DATA.md 15-minute rule) and the time splits used by Q1
-- (decision 27: a run is done at finished_at).
-- End of data = 2026-12-01 00:00 UTC (data runs to 30 Nov 2026).

CREATE TABLE staging.stg_enrich_runs AS
WITH RECURSIVE
ordered AS (
    -- Each workspace's identical requests (same fingerprint) in submission order.
    SELECT run_id, workspace_id, fingerprint, created_at::timestamptz AS created,
           row_number() OVER (PARTITION BY workspace_id, fingerprint
                              ORDER BY created_at::timestamptz, run_id) AS rn
    FROM raw.enrich_runs
),
walk AS (
    -- Free repeats: an identical request within 15 minutes of the last run that
    -- actually executed. Free repeats don't restart the 15 minutes, so the walk
    -- carries the time of the last executed run (anchor) from row to row.
    -- Same rule as sql/profiling/04_enrich_runs.sql > run_free_repeats.
    SELECT run_id, workspace_id, fingerprint, rn, created,
           created AS anchor, false AS is_free_repeat
    FROM ordered
    WHERE rn = 1
    UNION ALL
    SELECT o.run_id, o.workspace_id, o.fingerprint, o.rn, o.created,
           CASE WHEN o.created - w.anchor <= interval '15 minutes' THEN w.anchor ELSE o.created END,
           o.created - w.anchor <= interval '15 minutes'
    FROM walk w
    JOIN ordered o
      ON o.workspace_id = w.workspace_id
     AND o.fingerprint = w.fingerprint
     AND o.rn = w.rn + 1
),
call_numbers AS (
    -- Call IDs are a running number ('call_0000001'); a missing number is a lost call.
    SELECT run_id, substring(call_id FROM 6)::int AS n
    FROM staging.stg_provider_calls
),
bounds AS (
    SELECT min(n) AS lo, max(n) AS hi FROM call_numbers
),
gap_runs AS (
    -- #19: a run is flagged when one of its calls sits next to a missing call number,
    -- including just before its first or just after its last logged call (46 runs,
    -- which include all 32 runs whose ledger charge doesn't match their calls).
    SELECT DISTINCT c.run_id
    FROM call_numbers c
    CROSS JOIN bounds b
    WHERE (c.n > b.lo AND NOT EXISTS (SELECT 1 FROM call_numbers x WHERE x.n = c.n - 1))
       OR (c.n < b.hi AND NOT EXISTS (SELECT 1 FROM call_numbers x WHERE x.n = c.n + 1))
),
typed AS (
    SELECT
        r.*,
        r.created_at::timestamptz AS created_ts,
        r.started_at::timestamptz AS started_ts,
        nullif(r.finished_at, '')::timestamptz AS finished_ts,
        r.heartbeat_at::timestamptz AS heartbeat_ts,
        r.request_json::jsonb AS request
    FROM raw.enrich_runs r
)
SELECT
    t.run_id,
    t.workspace_id,
    t.user_id,
    t.source,
    CASE
        -- #7: case variants and 'success' / 'canceled' spellings.
        WHEN lower(t.status) IN ('succeeded', 'success') THEN 'succeeded'
        -- #8: 'error' behaves like 'failed' (decision 22).
        WHEN lower(t.status) IN ('failed', 'error') THEN 'failed'
        WHEN lower(t.status) IN ('cancelled', 'canceled') THEN 'cancelled'
        -- #9: 'running' with a heartbeat more than 1 hour before the end of data
        -- means the worker died (decision 23).
        WHEN lower(t.status) = 'running'
         AND t.heartbeat_ts < timestamptz '2026-12-01 00:00:00+00' - interval '1 hour' THEN 'abandoned'
        WHEN lower(t.status) = 'running' THEN 'running'
        -- Anything else stays NULL, which test_status_canonical reports.
    END AS status,
    -- #8: original value kept.
    t.status AS status_raw,
    t.created_ts AS created_at,
    t.started_ts AS started_at,
    t.finished_ts AS finished_at,
    t.heartbeat_ts AS heartbeat_at,
    t.attempt::int AS attempt,
    t.requeue_count::int AS requeue_count,
    t.row_count::int AS row_count,
    t.request,
    t.request->>'tool' AS tool,
    ARRAY(SELECT jsonb_array_elements_text(t.request->'fields')) AS fields,
    t.fingerprint,
    -- #10: started_at is 1-5 s before created_at on 117 runs (clock skew), so the
    -- queue wait is clamped at 0 and the runs are flagged (decision 24).
    extract(epoch FROM greatest(t.started_ts, t.created_ts) - t.created_ts) AS queue_wait_s,
    t.started_ts < t.created_ts AS clock_skew,
    -- #20: a run is done at finished_at, not at its last provider call (decision 27).
    -- NULL when it never finished.
    extract(epoch FROM t.finished_ts - t.started_ts) AS processing_s,
    extract(epoch FROM t.finished_ts - t.created_ts) AS duration_s,
    coalesce(w.is_free_repeat, false) AS is_free_repeat,
    -- #19: documented gap, not estimated (decision 26).
    (g.run_id IS NOT NULL) AS has_call_gap,
    t._source_file,
    t._line_no
FROM typed t
LEFT JOIN walk w ON w.run_id = t.run_id
LEFT JOIN gap_runs g ON g.run_id = t.run_id;
