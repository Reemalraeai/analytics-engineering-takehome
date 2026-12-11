-- Profiling: raw.workspaces and raw.plans (read-only).
-- Timestamps without an offset are read as UTC (DATA.md: timestamps are UTC
-- unless they carry an offset), so fix the session time zone first.
SET TIME ZONE 'UTC';

-- [ws_dup_id] Is workspace_id unique?
SELECT count(*) - count(DISTINCT workspace_id) AS duplicate_ids
FROM raw.workspaces;

-- [ws_full_dup] Fully duplicated rows (all source columns identical).
SELECT count(*) AS duplicated_rows
FROM (
    SELECT workspace_id, name, plan, byok, created_at
    FROM raw.workspaces
    GROUP BY 1, 2, 3, 4, 5
    HAVING count(*) > 1
) d;

-- [ws_blanks] Empty strings per column.
SELECT
    count(*) FILTER (WHERE workspace_id = '') AS workspace_id,
    count(*) FILTER (WHERE name = '')         AS name,
    count(*) FILTER (WHERE plan = '')         AS plan,
    count(*) FILTER (WHERE byok = '')         AS byok,
    count(*) FILTER (WHERE created_at = '')   AS created_at
FROM raw.workspaces;

-- [ws_byok_values] All spellings used for the byok boolean.
SELECT byok, count(*) AS n, (array_agg(workspace_id ORDER BY workspace_id))[1:3] AS examples
FROM raw.workspaces
GROUP BY byok
ORDER BY n DESC;

-- [ws_byok_nonstandard] byok not written as plain true/false (variants + blanks).
SELECT count(*) AS n,
       count(*) FILTER (WHERE byok = '') AS blank,
       (array_agg(workspace_id ORDER BY workspace_id))[1:3] AS examples
FROM raw.workspaces
WHERE byok NOT IN ('true', 'false');

-- [ws_byok_blank_evidence] For blank byok: what key type do their provider calls use?
-- (Evidence for how to fill the blank.)
SELECT w.workspace_id,
       count(*) FILTER (WHERE coalesce(c.payload->>'key', c.payload->>'key_type') = 'managed') AS managed_calls,
       count(*) FILTER (WHERE coalesce(c.payload->>'key', c.payload->>'key_type') = 'byok')    AS byok_calls
FROM raw.workspaces w
LEFT JOIN raw.provider_calls c
       ON coalesce(c.payload->>'ws', c.payload->>'workspace_id') = w.workspace_id
WHERE w.byok = ''
GROUP BY w.workspace_id
ORDER BY w.workspace_id;

-- [ws_plan_values] Plan values, and any not found in raw.plans.
SELECT w.plan, count(*) AS n, (p.plan IS NOT NULL) AS in_plans
FROM raw.workspaces w
LEFT JOIN raw.plans p ON p.plan = w.plan
GROUP BY w.plan, p.plan
ORDER BY n DESC;

-- [ws_created_at_format] Shape of created_at (digits replaced by 9).
SELECT regexp_replace(created_at, '[0-9]', '9', 'g') AS shape, count(*) AS n
FROM raw.workspaces
GROUP BY 1;

-- [ws_created_at_range] created_at range; anything after the data ends (2026-11-30)?
SELECT min(created_at::timestamptz) AS first_created,
       max(created_at::timestamptz) AS last_created,
       count(*) FILTER (WHERE created_at::timestamptz >= '2026-12-01') AS after_data_end
FROM raw.workspaces;

-- [ws_same_created_at] Workspaces sharing an identical created_at timestamp.
SELECT created_at, count(*) AS n, array_agg(workspace_id ORDER BY workspace_id) AS workspaces,
       array_agg(name ORDER BY workspace_id) AS names
FROM raw.workspaces
GROUP BY created_at
HAVING count(*) > 1;

-- [ws_internal] Internal / test workspaces (name or the shared 2026-05-04 00:00 creation time)
-- and how much activity they carry.
SELECT w.workspace_id, w.name, w.plan,
       (SELECT count(*) FROM raw.users u WHERE u.workspace_id = w.workspace_id) AS users,
       (SELECT count(*) FROM raw.enrich_runs r WHERE r.workspace_id = w.workspace_id) AS runs,
       (SELECT count(*) FROM raw.provider_calls c
         WHERE coalesce(c.payload->>'ws', c.payload->>'workspace_id') = w.workspace_id) AS provider_calls,
       (SELECT count(*) FROM raw.credit_ledger l WHERE l.workspace_id = w.workspace_id) AS ledger_rows,
       (SELECT count(*) FROM raw.subscriptions s WHERE s.workspace_id = w.workspace_id) AS subscriptions,
       (SELECT count(*) FROM raw.product_events e WHERE e.workspace_id = w.workspace_id) AS events
FROM raw.workspaces w
WHERE w.name ~* '(test|demo|internal|qa\M|sandbox)' OR w.created_at = '2026-05-04T00:00:00.000Z'
ORDER BY w.workspace_id;

-- [ws_internal_totals] Totals for the internal workspaces.
SELECT count(*) AS workspaces,
       (SELECT count(*) FROM raw.enrich_runs WHERE workspace_id IN ('ws_015', 'ws_022', 'ws_030')) AS runs,
       (SELECT count(*) FROM raw.provider_calls
         WHERE coalesce(payload->>'ws', payload->>'workspace_id') IN ('ws_015', 'ws_022', 'ws_030')) AS provider_calls,
       (SELECT count(*) FROM raw.users WHERE workspace_id IN ('ws_015', 'ws_022', 'ws_030')) AS users
FROM raw.workspaces
WHERE workspace_id IN ('ws_015', 'ws_022', 'ws_030');

-- [ws_dup_name] Same name (case/space-insensitive) on more than one workspace.
SELECT lower(btrim(name)) AS name, count(*) AS n, array_agg(workspace_id ORDER BY workspace_id) AS workspaces
FROM raw.workspaces
GROUP BY 1
HAVING count(*) > 1;

-- [ws_no_users] Workspaces with no users.
SELECT count(*) AS n, (array_agg(w.workspace_id ORDER BY w.workspace_id))[1:3] AS examples
FROM raw.workspaces w
WHERE NOT EXISTS (SELECT 1 FROM raw.users u WHERE u.workspace_id = w.workspace_id);

-- [plans_values] plans: unique plan, numeric price, no blanks.
SELECT count(*) AS n,
       count(DISTINCT plan) AS distinct_plans,
       count(*) FILTER (WHERE usd_per_credit !~ '^[0-9]+(\.[0-9]+)?$') AS non_numeric_price
FROM raw.plans;

-- [ws_activity_before_created] Runs, product events, provider calls and ledger rows
-- dated before their workspace's created_at (found while building the marts, #43).
SELECT
    (SELECT count(*) FROM raw.enrich_runs r JOIN raw.workspaces w USING (workspace_id)
      WHERE r.created_at::timestamptz < w.created_at::timestamptz) AS runs,
    (SELECT count(DISTINCT r.workspace_id) FROM raw.enrich_runs r JOIN raw.workspaces w USING (workspace_id)
      WHERE r.created_at::timestamptz < w.created_at::timestamptz) AS workspaces,
    (SELECT array_agg(r.run_id ORDER BY r.run_id) FROM raw.enrich_runs r JOIN raw.workspaces w USING (workspace_id)
      WHERE r.created_at::timestamptz < w.created_at::timestamptz) AS example_runs,
    (SELECT max(w.created_at::timestamptz - r.created_at::timestamptz) FROM raw.enrich_runs r JOIN raw.workspaces w USING (workspace_id)
      WHERE r.created_at::timestamptz < w.created_at::timestamptz) AS max_gap,
    (SELECT count(*) FROM raw.product_events e JOIN raw.workspaces w USING (workspace_id)
      WHERE e.at::timestamptz < w.created_at::timestamptz) AS events,
    (SELECT count(*) FROM raw.provider_calls c JOIN raw.workspaces w
         ON w.workspace_id = coalesce(c.payload->>'ws', c.payload->>'workspace_id')
      WHERE CASE WHEN c.payload ? 'ts' THEN to_timestamp((c.payload->>'ts')::bigint / 1000.0)
                 ELSE (c.payload->>'called_at')::timestamptz END < w.created_at::timestamptz) AS provider_call_rows,
    (SELECT count(*) FROM raw.credit_ledger l JOIN raw.workspaces w USING (workspace_id)
      WHERE l.at::timestamptz < w.created_at::timestamptz) AS ledger_rows;

-- [ws_sub_before_created] Subscriptions starting before created_at, and by how much.
-- Subscription times have no milliseconds; created_at has them.
SELECT count(*) AS subscriptions,
       count(*) FILTER (WHERE w.created_at::timestamptz - s.started_at::timestamptz < interval '1 second') AS under_1_second,
       max(w.created_at::timestamptz - s.started_at::timestamptz) AS max_gap
FROM raw.subscriptions s
JOIN raw.workspaces w USING (workspace_id)
WHERE s.started_at::timestamptz < w.created_at::timestamptz;
