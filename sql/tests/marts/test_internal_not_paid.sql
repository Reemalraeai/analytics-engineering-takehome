-- #3: internal workspaces are never paying customers: every one of their plan periods has
-- mrr_usd = 0 and is_paid = false, and each internal workspace has a period.

SELECT p.workspace_id, p.valid_from, p.plan, p.mrr_usd, p.is_paid, 'paid or MRR on internal' AS problem
FROM marts.workspace_plan_periods p
JOIN staging.stg_workspaces w ON w.workspace_id = p.workspace_id
WHERE w.is_internal
  AND (p.mrr_usd <> 0 OR p.is_paid OR NOT p.is_internal)
UNION ALL
SELECT w.workspace_id, NULL, NULL, NULL, NULL, 'internal workspace has no period'
FROM staging.stg_workspaces w
WHERE w.is_internal
  AND NOT EXISTS (SELECT 1 FROM marts.workspace_plan_periods p WHERE p.workspace_id = w.workspace_id);
