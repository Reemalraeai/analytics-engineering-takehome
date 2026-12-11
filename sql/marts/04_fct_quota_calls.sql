-- marts.fct_quota_calls: one row per provider call that counts against our quota.
-- DATA.md: every call made with our keys (managed) that returns HTTP 200 counts.
-- #18: staging already holds one row per call ID (duplicates removed).
-- #19: the 150 lost calls of 2026-11-02/03 are missing here (decision 26: not estimated).
-- #3: internal workspaces are kept: their calls use real quota (decision 19).

CREATE TABLE marts.fct_quota_calls AS
SELECT
    c.call_id,
    c.called_at,
    c.called_at::date AS call_date,
    date_trunc('month', c.called_at)::date AS call_month,
    c.provider,
    c.field,
    c.workspace_id,
    w.is_internal,
    c.run_id,
    c.cost_usd,
    c.credits
FROM staging.stg_provider_calls c
JOIN staging.stg_workspaces w ON w.workspace_id = c.workspace_id
WHERE c.key_type = 'managed'
  AND c.http_status = 200;
