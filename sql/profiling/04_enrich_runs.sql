-- Profiling: raw.enrich_runs (read-only).
-- Data period ends 2026-11-30; "end of data" below = 2026-12-01T00:00:00Z.
SET TIME ZONE 'UTC';

-- [run_dup_id] Is run_id unique?
SELECT count(*) - count(DISTINCT run_id) AS duplicate_ids
FROM raw.enrich_runs;

-- [run_blanks] Empty strings per column (only finished_at is expected to be blank).
SELECT
    count(*) FILTER (WHERE workspace_id = '')  AS workspace_id,
    count(*) FILTER (WHERE user_id = '')       AS user_id,
    count(*) FILTER (WHERE source = '')        AS source,
    count(*) FILTER (WHERE created_at = '')    AS created_at,
    count(*) FILTER (WHERE started_at = '')    AS started_at,
    count(*) FILTER (WHERE finished_at = '')   AS finished_at,
    count(*) FILTER (WHERE heartbeat_at = '')  AS heartbeat_at,
    count(*) FILTER (WHERE status = '')        AS status,
    count(*) FILTER (WHERE request_json = '')  AS request_json,
    count(*) FILTER (WHERE fingerprint = '')   AS fingerprint
FROM raw.enrich_runs;

-- [run_status_values] Raw status spellings.
SELECT status, count(*) AS n, (array_agg(run_id ORDER BY run_id))[1:3] AS examples
FROM raw.enrich_runs
GROUP BY status
ORDER BY n DESC;

-- [run_status_nonstandard] Rows whose status is not one of the lowercase canonical
-- values succeeded / failed / cancelled / running.
SELECT count(*) AS n,
       count(*) FILTER (WHERE lower(status) IN ('succeeded', 'failed', 'cancelled', 'running')) AS case_only,
       count(*) FILTER (WHERE lower(status) IN ('success', 'canceled')) AS spelling_variant,
       count(*) FILTER (WHERE lower(status) = 'error') AS error_synonym,
       (array_agg(run_id ORDER BY run_id))[1:3] AS examples
FROM raw.enrich_runs
WHERE status NOT IN ('succeeded', 'failed', 'cancelled', 'running');

-- [run_error_vs_failed] Do 'error' runs behave like 'failed' runs? (credits, calls, finish)
SELECT lower(status) AS status, count(*) AS runs,
       count(*) FILTER (WHERE finished_at = '') AS no_finish,
       round(avg(attempt::int), 2) AS avg_attempt,
       count(*) FILTER (WHERE EXISTS (SELECT 1 FROM raw.credit_ledger l
                                      WHERE l.run_id = r.run_id AND l.kind = 'charge' AND l.credits::int > 0)) AS runs_with_charge
FROM raw.enrich_runs r
WHERE lower(status) IN ('error', 'failed')
GROUP BY 1;

-- [run_finished_blank_by_status] Blank finished_at by (lower-cased) status.
SELECT lower(status) AS status,
       count(*) FILTER (WHERE finished_at = '')  AS finished_blank,
       count(*) FILTER (WHERE finished_at <> '') AS finished_set
FROM raw.enrich_runs
GROUP BY 1
ORDER BY 1;

-- [run_ts_format] Timestamp shapes in all four timestamp columns.
SELECT col, regexp_replace(v, '[0-9]', '9', 'g') AS shape, count(*) AS n
FROM raw.enrich_runs,
     LATERAL (VALUES ('created_at', created_at), ('started_at', started_at),
                     ('finished_at', finished_at), ('heartbeat_at', heartbeat_at)) t(col, v)
GROUP BY 1, 2
ORDER BY 1, 2;

-- [run_time_order] Impossible orderings between timestamps.
SELECT
    count(*) FILTER (WHERE started_at::timestamptz < created_at::timestamptz) AS started_before_created,
    count(*) FILTER (WHERE finished_at <> '' AND finished_at::timestamptz < started_at::timestamptz) AS finished_before_started,
    count(*) FILTER (WHERE heartbeat_at::timestamptz < started_at::timestamptz) AS heartbeat_before_started,
    count(*) FILTER (WHERE finished_at <> '' AND heartbeat_at::timestamptz > finished_at::timestamptz) AS heartbeat_after_finished,
    (array_agg(run_id ORDER BY run_id) FILTER (WHERE started_at::timestamptz < created_at::timestamptz))[1:3] AS started_before_created_examples
FROM raw.enrich_runs;

-- [run_started_before_created_detail] How far before created_at, by source.
SELECT source, count(*) AS n,
       min(created_at::timestamptz - started_at::timestamptz) AS min_gap,
       max(created_at::timestamptz - started_at::timestamptz) AS max_gap
FROM raw.enrich_runs
WHERE started_at::timestamptz < created_at::timestamptz
GROUP BY source;

-- [run_range] Created/finished range vs the data period (1 Sep - 30 Nov 2026).
SELECT min(created_at::timestamptz) AS first_created, max(created_at::timestamptz) AS last_created,
       count(*) FILTER (WHERE created_at::timestamptz < '2026-09-01' OR created_at::timestamptz >= '2026-12-01') AS outside_period
FROM raw.enrich_runs;

-- [run_stuck] Runs still 'running': age of last heartbeat at the end of the data.
SELECT CASE WHEN age < interval '5 minutes' THEN 'a) < 5 min (plausibly still running)'
            WHEN age < interval '1 hour'    THEN 'b) 5-60 min'
            WHEN age < interval '1 day'     THEN 'c) 1-24 h'
            ELSE 'd) > 1 day' END AS heartbeat_age,
       count(*) AS n, (array_agg(run_id ORDER BY run_id))[1:3] AS examples
FROM (
    SELECT run_id, timestamptz '2026-12-01T00:00:00Z' - heartbeat_at::timestamptz AS age
    FROM raw.enrich_runs
    WHERE lower(status) = 'running'
) x
GROUP BY 1
ORDER BY 1;

-- [run_heartbeat_gap_completed] For comparison: longest heartbeat silence before finish
-- on runs that did finish (how long can a healthy run go without a heartbeat?).
SELECT max(finished_at::timestamptz - started_at::timestamptz) AS max_duration,
       percentile_cont(0.99) WITHIN GROUP (ORDER BY extract(epoch FROM finished_at::timestamptz - started_at::timestamptz)) AS p99_duration_s
FROM raw.enrich_runs
WHERE finished_at <> '';

-- [run_retry_consistency] attempt should equal requeue_count + 1.
SELECT attempt, requeue_count, count(*) AS n
FROM raw.enrich_runs
GROUP BY 1, 2
ORDER BY 1, 2;

-- [run_retry_queue_time] Queue wait (created -> started) for first attempts vs retried runs.
SELECT attempt,
       count(*) AS n,
       percentile_cont(0.5) WITHIN GROUP (ORDER BY extract(epoch FROM started_at::timestamptz - created_at::timestamptz)) AS median_wait_s,
       max(started_at::timestamptz - created_at::timestamptz) AS max_wait
FROM raw.enrich_runs
GROUP BY attempt
ORDER BY attempt;

-- [run_orphan_links] workspace_id / user_id not found, or user in a different workspace.
SELECT
    count(*) FILTER (WHERE w.workspace_id IS NULL) AS unknown_workspace,
    count(*) FILTER (WHERE u.user_id IS NULL) AS unknown_user,
    count(*) FILTER (WHERE u.user_id IS NOT NULL AND u.workspace_id <> r.workspace_id) AS user_in_other_workspace,
    (array_agg(r.run_id ORDER BY r.run_id) FILTER (WHERE u.workspace_id <> r.workspace_id))[1:3] AS examples
FROM raw.enrich_runs r
LEFT JOIN raw.workspaces w ON w.workspace_id = r.workspace_id
LEFT JOIN raw.users u ON u.user_id = r.user_id;

-- [run_request_json] request_json parses as JSON; field values used.
SELECT f AS field, count(*) AS runs
FROM raw.enrich_runs, jsonb_array_elements_text(request_json::jsonb -> 'fields') f
GROUP BY f
ORDER BY runs DESC;

-- [run_phone_before_launch] Runs asking for phone before phone launched (2026-10-15).
SELECT count(*) AS n, (array_agg(run_id ORDER BY run_id))[1:3] AS examples
FROM raw.enrich_runs
WHERE request_json::jsonb -> 'fields' ? 'phone'
  AND created_at::timestamptz < '2026-10-15';

-- [run_fingerprint_consistency] Fingerprint = hash(workspace + request): one fingerprint
-- should map to one workspace and one request, and vice versa.
SELECT
    (SELECT count(*) FROM (SELECT fingerprint FROM raw.enrich_runs GROUP BY 1
                           HAVING count(DISTINCT workspace_id) > 1 OR count(DISTINCT request_json) > 1) a) AS fp_with_many_requests,
    (SELECT count(*) FROM (SELECT workspace_id, request_json FROM raw.enrich_runs GROUP BY 1, 2
                           HAVING count(DISTINCT fingerprint) > 1) b) AS request_with_many_fps;

-- [run_top_fingerprints] Most-repeated requests (bursts of identical requests).
SELECT fingerprint, workspace_id, count(*) AS runs,
       min(created_at::timestamptz) AS first_run, max(created_at::timestamptz) AS last_run
FROM raw.enrich_runs
GROUP BY 1, 2
ORDER BY runs DESC
LIMIT 5;

-- [run_free_repeats] Identical request (same workspace + fingerprint) within 15 minutes of
-- the last run that actually executed. Free repeats do NOT restart the 15 minutes, so
-- this walks each fingerprint's runs in created_at order, carrying the time of the
-- last executed run. Then compares with runs that have no provider calls.
WITH RECURSIVE ordered AS (
    SELECT run_id, workspace_id, fingerprint, created_at::timestamptz AS created,
           row_number() OVER (PARTITION BY workspace_id, fingerprint ORDER BY created_at::timestamptz, run_id) AS rn
    FROM raw.enrich_runs
),
walk AS (
    SELECT run_id, workspace_id, fingerprint, rn, created, created AS anchor, false AS is_free_repeat
    FROM ordered WHERE rn = 1
    UNION ALL
    SELECT o.run_id, o.workspace_id, o.fingerprint, o.rn, o.created,
           CASE WHEN o.created - w.anchor <= interval '15 minutes' THEN w.anchor ELSE o.created END,
           (o.created - w.anchor <= interval '15 minutes')
    FROM walk w
    JOIN ordered o ON o.workspace_id = w.workspace_id AND o.fingerprint = w.fingerprint AND o.rn = w.rn + 1
),
calls AS (
    SELECT DISTINCT coalesce(payload->>'run', payload->>'run_id') AS run_id
    FROM raw.provider_calls
)
SELECT w.is_free_repeat,
       (c.run_id IS NOT NULL) AS has_provider_calls,
       count(*) AS runs,
       (array_agg(w.run_id ORDER BY w.run_id))[1:3] AS examples
FROM walk w
LEFT JOIN calls c ON c.run_id = w.run_id
GROUP BY 1, 2
ORDER BY 1, 2;

-- [run_no_calls_breakdown] Runs with no provider calls, by status and free-repeat flag.
WITH RECURSIVE ordered AS (
    SELECT run_id, workspace_id, fingerprint, created_at::timestamptz AS created,
           row_number() OVER (PARTITION BY workspace_id, fingerprint ORDER BY created_at::timestamptz, run_id) AS rn
    FROM raw.enrich_runs
),
walk AS (
    SELECT run_id, workspace_id, fingerprint, rn, created, created AS anchor, false AS is_free_repeat
    FROM ordered WHERE rn = 1
    UNION ALL
    SELECT o.run_id, o.workspace_id, o.fingerprint, o.rn, o.created,
           CASE WHEN o.created - w.anchor <= interval '15 minutes' THEN w.anchor ELSE o.created END,
           (o.created - w.anchor <= interval '15 minutes')
    FROM walk w
    JOIN ordered o ON o.workspace_id = w.workspace_id AND o.fingerprint = w.fingerprint AND o.rn = w.rn + 1
)
SELECT lower(r.status) AS status, w.is_free_repeat, count(*) AS runs_without_calls,
       (array_agg(r.run_id ORDER BY r.run_id))[1:3] AS examples
FROM raw.enrich_runs r
JOIN walk w USING (run_id)
WHERE NOT EXISTS (SELECT 1 FROM raw.provider_calls c
                  WHERE coalesce(c.payload->>'run', c.payload->>'run_id') = r.run_id)
GROUP BY 1, 2
ORDER BY 1, 2;

-- [run_free_repeat_credits] Credits charged on free repeats (should be none).
WITH RECURSIVE ordered AS (
    SELECT run_id, workspace_id, fingerprint, created_at::timestamptz AS created,
           row_number() OVER (PARTITION BY workspace_id, fingerprint ORDER BY created_at::timestamptz, run_id) AS rn
    FROM raw.enrich_runs
),
walk AS (
    SELECT run_id, workspace_id, fingerprint, rn, created, created AS anchor, false AS is_free_repeat
    FROM ordered WHERE rn = 1
    UNION ALL
    SELECT o.run_id, o.workspace_id, o.fingerprint, o.rn, o.created,
           CASE WHEN o.created - w.anchor <= interval '15 minutes' THEN w.anchor ELSE o.created END,
           (o.created - w.anchor <= interval '15 minutes')
    FROM walk w
    JOIN ordered o ON o.workspace_id = w.workspace_id AND o.fingerprint = w.fingerprint AND o.rn = w.rn + 1
)
SELECT count(DISTINCT w.run_id) AS free_repeats_with_ledger_rows,
       count(DISTINCT w.run_id) FILTER (WHERE l.kind = 'charge' AND l.credits::int > 0) AS free_repeats_charged,
       coalesce(sum(l.credits::int) FILTER (WHERE l.kind = 'charge'), 0) AS credits_charged,
       (array_agg(DISTINCT w.run_id) FILTER (WHERE l.kind = 'charge' AND l.credits::int > 0))[1:3] AS examples
FROM walk w
JOIN raw.credit_ledger l ON l.run_id = w.run_id
WHERE w.is_free_repeat;
