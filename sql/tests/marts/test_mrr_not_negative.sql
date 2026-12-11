-- MRR is never negative, in any table that holds it.

SELECT 'workspace_plan_periods' AS table_name, workspace_id || '|' || valid_from AS key, mrr_usd AS mrr
FROM marts.workspace_plan_periods WHERE mrr_usd < 0
UNION ALL
SELECT 'q4_monthly_growth', month::text, mrr_month_end_usd
FROM marts.q4_monthly_growth WHERE mrr_month_end_usd < 0
UNION ALL
SELECT 'q7_mrr_monthly (start)', month::text, mrr_start_usd
FROM marts.q7_mrr_monthly WHERE mrr_start_usd < 0
UNION ALL
SELECT 'q7_mrr_monthly (end)', month::text, mrr_end_usd
FROM marts.q7_mrr_monthly WHERE mrr_end_usd < 0;
