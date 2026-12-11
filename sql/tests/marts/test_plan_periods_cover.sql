-- #4: each workspace's plan periods run without gaps or overlaps from its start to 'infinity',
-- and every run falls in a period (so every run has a plan at run time).
-- #43: the start is first_seen_at (or an earlier subscription start), never later.

WITH ordered AS (
    SELECT p.*,
           lag(valid_to) OVER (PARTITION BY workspace_id ORDER BY valid_from) AS prev_to,
           row_number() OVER (PARTITION BY workspace_id ORDER BY valid_from DESC) AS from_last
    FROM marts.workspace_plan_periods p
)
SELECT workspace_id, valid_from::text AS at, 'empty or reversed period' AS problem
FROM ordered WHERE valid_from >= valid_to
UNION ALL
SELECT workspace_id, valid_from::text, 'gap or overlap with previous period'
FROM ordered WHERE prev_to IS NOT NULL AND prev_to <> valid_from
UNION ALL
SELECT workspace_id, valid_to::text, 'last period does not stay open'
FROM ordered WHERE from_last = 1 AND valid_to <> timestamptz 'infinity'
UNION ALL
SELECT o.workspace_id, o.valid_from::text, 'first period starts after the workspace was first seen'
FROM ordered o
JOIN marts.dim_workspace w ON w.workspace_id = o.workspace_id
WHERE o.prev_to IS NULL AND o.valid_from > w.first_seen_at
UNION ALL
SELECT w.workspace_id, NULL, 'workspace has no period'
FROM staging.stg_workspaces w
WHERE NOT EXISTS (SELECT 1 FROM marts.workspace_plan_periods p WHERE p.workspace_id = w.workspace_id)
UNION ALL
SELECT run_id, created_at::text, 'run has no plan at run time'
FROM marts.fct_runs WHERE plan_at_run IS NULL;
