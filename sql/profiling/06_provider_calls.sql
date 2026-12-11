-- Profiling: raw.provider_calls and raw.provider_quotas (read-only).
-- Two JSON formats exist. "Old" uses keys id/ts/ws/key/run/status/result/cost_usd/
-- credits/latency; "new" uses call_id/called_at/workspace_id/key_type/run_id/
-- http_status/outcome/vendor_cost_cents/credits_charged/latency_ms.
-- coalesce(old_key, new_key) reads the same fact from either format.
SET TIME ZONE 'UTC';

-- [pc_formats] Key sets, and which files use each.
SELECT (SELECT string_agg(k, ',' ORDER BY k) FROM jsonb_object_keys(payload) k) AS key_set,
       count(*) AS n, min(_source_file) AS first_file, max(_source_file) AS last_file
FROM raw.provider_calls
GROUP BY 1;

-- [pc_format_switch] Any file that mixes both formats? (switch date = first new-format file)
SELECT count(*) FILTER (WHERE has_old AND has_new) AS mixed_files,
       max(_source_file) FILTER (WHERE has_old) AS last_old_file,
       min(_source_file) FILTER (WHERE has_new) AS first_new_file
FROM (
    SELECT _source_file, bool_or(payload ? 'ts') AS has_old, bool_or(payload ? 'called_at') AS has_new
    FROM raw.provider_calls GROUP BY 1
) f;

-- [pc_file_vs_timestamp] Does each call's own timestamp fall on its file's date?
SELECT count(*) FILTER (WHERE call_date <> file_date) AS wrong_day, count(*) AS total
FROM (
    SELECT substring(_source_file FROM '(\d{4}-\d{2}-\d{2})')::date AS file_date,
           coalesce(to_timestamp((payload->>'ts')::bigint / 1000.0), (payload->>'called_at')::timestamptz)::date AS call_date
    FROM raw.provider_calls
) x;

-- [pc_ts_formats] Timestamp representation: epoch milliseconds (old) vs ISO text (new).
SELECT CASE WHEN payload ? 'ts' THEN 'old: ts ' || jsonb_typeof(payload->'ts')
            ELSE 'new: called_at ' || regexp_replace(payload->>'called_at', '[0-9]', '9', 'g') END AS ts_form,
       count(*) AS n
FROM raw.provider_calls
GROUP BY 1;

-- [pc_provider_case] Provider name spellings by format.
SELECT payload->>'provider' AS provider, (payload ? 'ts') AS old_format, count(*) AS n
FROM raw.provider_calls
GROUP BY 1, 2
ORDER BY 1;

-- [pc_provider_nonstandard] Rows whose provider is not lowercase.
SELECT count(*) AS n, (array_agg(coalesce(payload->>'id', payload->>'call_id') ORDER BY _source_file, _line_no))[1:3] AS examples
FROM raw.provider_calls
WHERE payload->>'provider' <> lower(payload->>'provider');

-- [pc_dup_ids] Duplicate call IDs: how many, and are the duplicate rows identical?
SELECT count(*) AS duplicated_ids,
       coalesce(sum(n - 1), 0) AS extra_rows,
       count(*) FILTER (WHERE n_distinct_payloads > 1) AS ids_with_differing_rows,
       count(*) FILTER (WHERE same_file) AS dup_in_same_file,
       (array_agg(id ORDER BY id))[1:3] AS examples
FROM (
    SELECT coalesce(payload->>'id', payload->>'call_id') AS id, count(*) AS n,
           count(DISTINCT payload) AS n_distinct_payloads,
           count(DISTINCT _source_file) = 1 AS same_file
    FROM raw.provider_calls
    GROUP BY 1
    HAVING count(*) > 1
) d;

-- [pc_dup_by_format] Duplicate extra rows by format and file month.
SELECT (payload ? 'ts') AS old_format, substring(_source_file FROM '(\d{4}-\d{2})') AS month,
       count(*) - count(DISTINCT coalesce(payload->>'id', payload->>'call_id')) AS extra_rows
FROM raw.provider_calls
GROUP BY 1, 2
ORDER BY 2, 1;

-- [pc_missing_ids] Gaps in the call_<n> sequence (calls that should exist but are absent).
WITH ids AS (
    SELECT DISTINCT substring(coalesce(payload->>'id', payload->>'call_id') FROM 6)::int AS n
    FROM raw.provider_calls
),
gaps AS (
    SELECT n + 1 AS gap_start, lead(n) OVER (ORDER BY n) - 1 AS gap_end FROM ids
)
SELECT count(*) AS gaps, sum(gap_end - gap_start + 1) AS missing_ids,
       min(gap_start) AS first_missing, max(gap_end) AS last_missing,
       (array_agg('call_' || lpad(gap_start::text, 7, '0') ORDER BY gap_start))[1:3] AS examples
FROM gaps
WHERE gap_end >= gap_start;

-- [pc_missing_ids_runs] Runs touched by the gap: runs with calls on either side of a missing id.
WITH ids AS (
    SELECT DISTINCT ON (substring(coalesce(payload->>'id', payload->>'call_id') FROM 6)::int)
           substring(coalesce(payload->>'id', payload->>'call_id') FROM 6)::int AS n,
           coalesce(payload->>'run', payload->>'run_id') AS run_id
    FROM raw.provider_calls
    ORDER BY 1
),
seq AS (SELECT n, run_id, lead(n) OVER (ORDER BY n) AS next_n, lead(run_id) OVER (ORDER BY n) AS next_run FROM ids)
SELECT count(DISTINCT run_id) AS runs_with_gap_inside,
       (array_agg(DISTINCT run_id))[1:3] AS examples
FROM seq
WHERE next_n > n + 1 AND run_id = next_run;

-- [pc_status_outcome] HTTP status x outcome, by format.
SELECT (payload ? 'ts') AS old_format,
       coalesce(payload->>'status', payload->>'http_status') AS http_status,
       coalesce(payload->>'result', payload->>'outcome', '<null>') AS outcome,
       count(*) AS n
FROM raw.provider_calls
GROUP BY 1, 2, 3
ORDER BY 1, 2, 3;

-- [pc_outcome_on_errors] Outcome for non-200 calls: 'error' (old format) vs JSON null (new format).
SELECT (payload ? 'ts') AS old_format,
       coalesce(payload->>'status', payload->>'http_status') AS http_status,
       coalesce(payload->>'result', payload->>'outcome', '<null>') AS outcome,
       count(*) AS n,
       (array_agg(coalesce(payload->>'id', payload->>'call_id') ORDER BY _source_file, _line_no))[1:3] AS examples
FROM raw.provider_calls
WHERE coalesce(payload->>'status', payload->>'http_status') <> '200'
GROUP BY 1, 2, 3
ORDER BY 1, 2, 3;

-- [pc_429_by_format] 429 (rate limited) appears only in one format: by provider and month.
SELECT (payload ? 'ts') AS old_format, lower(payload->>'provider') AS provider,
       count(*) FILTER (WHERE coalesce(payload->>'status', payload->>'http_status') = '429') AS s429,
       count(*) AS calls
FROM raw.provider_calls
GROUP BY 1, 2
HAVING count(*) FILTER (WHERE coalesce(payload->>'status', payload->>'http_status') = '429') > 0
ORDER BY 1, 2;

-- [pc_429_by_day] 429s per day (to see whether they are a burst or continuous).
SELECT substring(_source_file FROM '(\d{4}-\d{2}-\d{2})') AS day, count(*) AS s429
FROM raw.provider_calls
WHERE coalesce(payload->>'status', payload->>'http_status') = '429'
GROUP BY 1
ORDER BY 1;

-- [pc_cost_units] Cost per successful call, by provider and format. Old field cost_usd is
-- in dollars, new field vendor_cost_cents in cents: same price, 100x apart in the raw numbers.
SELECT lower(payload->>'provider') AS provider,
       max((payload->>'cost_usd')::numeric) FILTER (WHERE payload ? 'ts') AS old_cost_usd_field,
       max((payload->>'vendor_cost_cents')::numeric) FILTER (WHERE payload ? 'called_at') AS new_vendor_cost_cents_field
FROM raw.provider_calls
GROUP BY 1
ORDER BY 1;

-- [pc_cost_zero] Which calls carry zero cost? (by key type and status)
SELECT coalesce(payload->>'key', payload->>'key_type') AS key_type,
       coalesce(payload->>'status', payload->>'http_status') AS http_status,
       count(*) FILTER (WHERE coalesce(payload->>'cost_usd', payload->>'vendor_cost_cents')::numeric = 0) AS zero_cost,
       count(*) FILTER (WHERE coalesce(payload->>'cost_usd', payload->>'vendor_cost_cents')::numeric > 0) AS positive_cost
FROM raw.provider_calls
GROUP BY 1, 2
ORDER BY 1, 2;

-- [pc_credits_rule] Credits per call: only managed + 200 + hit should carry credits;
-- phone hits = 10, other hits = 1.
SELECT coalesce(payload->>'key', payload->>'key_type') AS key_type,
       coalesce(payload->>'status', payload->>'http_status') AS http_status,
       coalesce(payload->>'result', payload->>'outcome', '<null>') AS outcome,
       payload->>'field' AS field,
       coalesce(payload->>'credits', payload->>'credits_charged') AS credits,
       count(*) AS n
FROM raw.provider_calls
GROUP BY 1, 2, 3, 4, 5
ORDER BY 1, 2, 3, 4, 5;

-- [pc_key_vs_byok] Key type on the call vs the workspace's byok flag.
SELECT lower(w.byok) AS ws_byok, coalesce(c.payload->>'key', c.payload->>'key_type') AS call_key, count(*) AS calls,
       count(DISTINCT w.workspace_id) AS workspaces
FROM raw.provider_calls c
JOIN raw.workspaces w ON w.workspace_id = coalesce(c.payload->>'ws', c.payload->>'workspace_id')
GROUP BY 1, 2
ORDER BY 1, 2;

-- [pc_key_mismatch] Calls whose key type contradicts the workspace's byok flag.
SELECT count(*) AS n,
       count(DISTINCT w.workspace_id) AS workspaces,
       (array_agg(coalesce(c.payload->>'id', c.payload->>'call_id') ORDER BY c._source_file, c._line_no))[1:3] AS examples
FROM raw.provider_calls c
JOIN raw.workspaces w ON w.workspace_id = coalesce(c.payload->>'ws', c.payload->>'workspace_id')
WHERE (lower(w.byok) IN ('true', '1', 'yes') AND coalesce(c.payload->>'key', c.payload->>'key_type') = 'managed')
   OR (lower(w.byok) IN ('false', '0', 'no') AND coalesce(c.payload->>'key', c.payload->>'key_type') = 'byok');

-- [pc_orphans] Calls whose run or workspace doesn't exist, or whose workspace differs from the run's.
SELECT count(*) FILTER (WHERE r.run_id IS NULL) AS unknown_run,
       count(*) FILTER (WHERE w.workspace_id IS NULL) AS unknown_workspace,
       count(*) FILTER (WHERE r.run_id IS NOT NULL AND r.workspace_id <> coalesce(c.payload->>'ws', c.payload->>'workspace_id')) AS workspace_mismatch,
       (array_agg(coalesce(c.payload->>'id', c.payload->>'call_id')) FILTER (WHERE r.run_id IS NULL))[1:3] AS examples
FROM raw.provider_calls c
LEFT JOIN raw.enrich_runs r ON r.run_id = coalesce(c.payload->>'run', c.payload->>'run_id')
LEFT JOIN raw.workspaces w ON w.workspace_id = coalesce(c.payload->>'ws', c.payload->>'workspace_id');

-- [pc_outside_run_window] Calls timed before the run started or after it finished.
SELECT count(*) FILTER (WHERE t < r.started_at::timestamptz) AS before_start,
       count(*) FILTER (WHERE r.finished_at <> '' AND t > r.finished_at::timestamptz) AS after_finish,
       count(*) AS total
FROM (
    SELECT coalesce(payload->>'run', payload->>'run_id') AS run_id,
           coalesce(to_timestamp((payload->>'ts')::bigint / 1000.0), (payload->>'called_at')::timestamptz) AS t
    FROM raw.provider_calls
) c
JOIN raw.enrich_runs r USING (run_id);

-- [pc_field_order] Provider waterfall order per field (DATA.md): providers used per field.
SELECT payload->>'field' AS field, lower(payload->>'provider') AS provider, count(*) AS n
FROM raw.provider_calls
GROUP BY 1, 2
ORDER BY 1, 2;

-- [pc_field_provider_wrong] Calls to a provider not in that field's list.
SELECT count(*) AS n
FROM raw.provider_calls
WHERE NOT (
       (payload->>'field' = 'email'    AND lower(payload->>'provider') IN ('provider_a', 'provider_b', 'provider_c'))
    OR (payload->>'field' = 'linkedin' AND lower(payload->>'provider') = 'provider_d')
    OR (payload->>'field' = 'phone'    AND lower(payload->>'provider') IN ('provider_e', 'provider_f'))
    OR (payload->>'field' = 'company'  AND lower(payload->>'provider') = 'provider_d'));

-- [pc_latency] Latency ranges by format (old 'latency' vs new 'latency_ms').
SELECT (payload ? 'ts') AS old_format,
       min(coalesce(payload->>'latency', payload->>'latency_ms')::numeric) AS min_latency,
       percentile_cont(0.5) WITHIN GROUP (ORDER BY coalesce(payload->>'latency', payload->>'latency_ms')::numeric) AS median_latency,
       max(coalesce(payload->>'latency', payload->>'latency_ms')::numeric) AS max_latency
FROM raw.provider_calls
GROUP BY 1;

-- [pc_runs_calls_after_finish] Runs whose last provider call is timed after finished_at
-- (first call is always at started_at). Matters for measuring run duration.
WITH per_run AS (
    SELECT coalesce(payload->>'run', payload->>'run_id') AS run_id,
           min(coalesce(to_timestamp((payload->>'ts')::bigint / 1000.0), (payload->>'called_at')::timestamptz)) AS first_call,
           max(coalesce(to_timestamp((payload->>'ts')::bigint / 1000.0), (payload->>'called_at')::timestamptz)) AS last_call
    FROM raw.provider_calls
    GROUP BY 1
)
SELECT count(*) AS finished_runs_with_calls,
       count(*) FILTER (WHERE p.first_call = r.started_at::timestamptz) AS first_call_at_start,
       count(*) FILTER (WHERE p.last_call > r.finished_at::timestamptz) AS last_call_after_finish,
       percentile_cont(0.5) WITHIN GROUP (ORDER BY extract(epoch FROM p.last_call - r.finished_at::timestamptz))
           FILTER (WHERE p.last_call > r.finished_at::timestamptz) AS median_overrun_s,
       max(p.last_call - r.finished_at::timestamptz) AS max_overrun,
       (array_agg(r.run_id ORDER BY r.run_id) FILTER (WHERE p.last_call > r.finished_at::timestamptz))[1:3] AS examples
FROM per_run p
JOIN raw.enrich_runs r USING (run_id)
WHERE r.finished_at <> '';

-- [pc_retry_attempt_calls] Re-queued runs: does a dead attempt leave extra calls behind?
-- Distinct calls per (row x field) should be similar for attempt 1 and later attempts.
WITH per_run AS (
    SELECT coalesce(payload->>'run', payload->>'run_id') AS run_id,
           count(DISTINCT coalesce(payload->>'id', payload->>'call_id')) AS calls
    FROM raw.provider_calls
    GROUP BY 1
)
SELECT r.attempt, count(*) AS runs,
       round(avg(p.calls::numeric / (r.row_count::int * jsonb_array_length(r.request_json::jsonb -> 'fields'))), 3) AS calls_per_row_field
FROM per_run p
JOIN raw.enrich_runs r USING (run_id)
GROUP BY r.attempt
ORDER BY r.attempt;

-- [quota_usage] Calls that count toward quota (managed key + HTTP 200, duplicates removed),
-- per provider per month, against provider_quotas.
WITH calls AS (
    SELECT DISTINCT ON (coalesce(payload->>'id', payload->>'call_id'))
           lower(payload->>'provider') AS provider,
           to_char(coalesce(to_timestamp((payload->>'ts')::bigint / 1000.0), (payload->>'called_at')::timestamptz), 'YYYY-MM') AS month,
           coalesce(payload->>'key', payload->>'key_type') AS key_type,
           coalesce(payload->>'status', payload->>'http_status') AS http_status
    FROM raw.provider_calls
    ORDER BY coalesce(payload->>'id', payload->>'call_id')
)
SELECT q.provider, q.month, q.monthly_quota_calls::int AS quota,
       count(c.provider) AS counted_calls,
       round(100.0 * count(c.provider) / q.monthly_quota_calls::int, 1) AS pct_of_quota
FROM raw.provider_quotas q
LEFT JOIN calls c ON c.provider = q.provider AND c.month = q.month
                 AND c.key_type = 'managed' AND c.http_status = '200'
GROUP BY q.provider, q.month, q.monthly_quota_calls
ORDER BY q.provider, q.month;

-- [quota_dup_effect] How much the duplicate rows would inflate quota usage if not removed.
SELECT lower(payload->>'provider') AS provider,
       count(*) - count(DISTINCT coalesce(payload->>'id', payload->>'call_id')) AS extra_counted_calls
FROM raw.provider_calls
WHERE coalesce(payload->>'key', payload->>'key_type') = 'managed'
  AND coalesce(payload->>'status', payload->>'http_status') = '200'
GROUP BY 1
ORDER BY 1;

-- [quota_internal_ws] Quota-counting calls made by internal/test workspaces (ws_015, ws_022, ws_030).
SELECT lower(payload->>'provider') AS provider, count(DISTINCT coalesce(payload->>'id', payload->>'call_id')) AS counted_calls
FROM raw.provider_calls
WHERE coalesce(payload->>'ws', payload->>'workspace_id') IN ('ws_015', 'ws_022', 'ws_030')
  AND coalesce(payload->>'key', payload->>'key_type') = 'managed'
  AND coalesce(payload->>'status', payload->>'http_status') = '200'
GROUP BY 1
ORDER BY 1;

-- [quota_table] provider_quotas: unique provider+month, numeric quotas, providers match calls.
SELECT count(*) AS n,
       count(DISTINCT (provider, month)) AS distinct_provider_months,
       count(*) FILTER (WHERE monthly_quota_calls !~ '^[0-9]+$') AS non_numeric,
       count(*) FILTER (WHERE provider NOT IN (SELECT DISTINCT lower(payload->>'provider') FROM raw.provider_calls)) AS provider_without_calls
FROM raw.provider_quotas;
