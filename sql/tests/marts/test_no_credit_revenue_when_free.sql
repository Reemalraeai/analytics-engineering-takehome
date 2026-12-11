-- Credit revenue is 0 on the free plan (credits are given away), for BYOK workspaces
-- (no credits) and for internal workspaces (#3: not customers).

SELECT run_id, workspace_id, plan_at_run, byok, is_internal, credit_revenue_usd
FROM marts.fct_runs
WHERE credit_revenue_usd <> 0
  AND (plan_at_run = 'free' OR byok OR is_internal);
