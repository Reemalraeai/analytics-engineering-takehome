-- Every marts table has one row per key, and no key is NULL.
-- Composite keys are joined with '|'; a NULL part makes the whole key NULL, so it is caught too.
-- Returns (table_name, key, rows) for each duplicate or missing key.

WITH keys AS (
    SELECT 'dim_workspace' AS table_name, workspace_id AS key FROM marts.dim_workspace
    UNION ALL SELECT 'workspace_plan_periods', workspace_id || '|' || valid_from FROM marts.workspace_plan_periods
    UNION ALL SELECT 'fct_runs', run_id FROM marts.fct_runs
    UNION ALL SELECT 'fct_quota_calls', call_id FROM marts.fct_quota_calls
    UNION ALL SELECT 'monthly_revenue', workspace_id || '|' || month FROM marts.monthly_revenue
    UNION ALL SELECT 'q1_changelog', change_date::text FROM marts.q1_changelog
    UNION ALL SELECT 'q1_weekly_timing', week_start::text FROM marts.q1_weekly_timing
    UNION ALL SELECT 'q1_weekly_outcomes', week_start::text FROM marts.q1_weekly_outcomes
    UNION ALL SELECT 'q1_monthly_summary', month::text FROM marts.q1_monthly_summary
    UNION ALL SELECT 'q1_slowness_by_dimension', dimension || '|' || value FROM marts.q1_slowness_by_dimension
    UNION ALL SELECT 'q1_provider_weekly', provider || '|' || week_start FROM marts.q1_provider_weekly
    UNION ALL SELECT 'q2_quota_monthly', provider || '|' || month FROM marts.q2_quota_monthly
    UNION ALL SELECT 'q2_nov_daily_cumulative', provider || '|' || call_date FROM marts.q2_nov_daily_cumulative
    UNION ALL SELECT 'q2_top_workspaces', group_label FROM marts.q2_top_workspaces
    UNION ALL SELECT 'q2_dec_forecast', provider FROM marts.q2_dec_forecast
    UNION ALL SELECT 'q3_workspace_margin', workspace_id FROM marts.q3_workspace_margin
    UNION ALL SELECT 'q3_segment_summary', segment FROM marts.q3_segment_summary
    UNION ALL SELECT 'q4_monthly_growth', month::text FROM marts.q4_monthly_growth
    UNION ALL SELECT 'q5_source_overlap', source_combo FROM marts.q5_source_overlap
    UNION ALL SELECT 'q5_field_values', source || '|' || record_id || '|' || field FROM marts.q5_field_values
    UNION ALL SELECT 'q5_field_coverage', source || '|' || field FROM marts.q5_field_coverage
    UNION ALL SELECT 'q5_field_agreement', field || '|' || source_a || '|' || source_b FROM marts.q5_field_agreement
    UNION ALL SELECT 'q5_source_freshness', source FROM marts.q5_source_freshness
    UNION ALL SELECT 'q5_field_scorecard', field || '|' || source FROM marts.q5_field_scorecard
    UNION ALL SELECT 'q6_channel_summary', attribution || '|' || channel FROM marts.q6_channel_summary
    UNION ALL SELECT 'q7_mrr_movements', subscription_id || '|' || movement FROM marts.q7_mrr_movements
    UNION ALL SELECT 'q7_mrr_monthly', month::text FROM marts.q7_mrr_monthly
    UNION ALL SELECT 'q7_leakage_items', category || '|' || item_id FROM marts.q7_leakage_items
    UNION ALL SELECT 'q7_leakage_summary', category FROM marts.q7_leakage_summary
    UNION ALL SELECT 'q7_leakage_by_type', leakage_type FROM marts.q7_leakage_by_type
)
SELECT table_name, key, count(*) AS rows
FROM keys
GROUP BY table_name, key
HAVING count(*) > 1 OR key IS NULL;
