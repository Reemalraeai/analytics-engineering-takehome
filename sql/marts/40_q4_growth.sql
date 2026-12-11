-- Q4 "Are we growing? I need something for investors."
-- Customers only: internal workspaces excluded (#3, decision 19).
-- May-Nov: signups, paying workspaces and MRR at month end (from workspace_plan_periods,
--   so cancellations end the paid plan at ended_at, #4).
-- Sep-Nov only (NULL before): active workspaces, runs, active users. Usage data starts 2026-09-01.
-- Month end = the first instant of the next month; a period covers it when
-- valid_from <= month_end < valid_to (same rule as q7_mrr_monthly).
-- Active user (decision 47): at least one run or product event in the month (#22: runs from
-- enrich_runs, events only for engagement). Runs count every request, free repeats included;
-- runs_executed leaves free repeats out.

CREATE TABLE marts.q4_monthly_growth AS
WITH months AS (
    SELECT m::date AS month, (m + interval '1 month') AS month_end
    FROM generate_series(date '2026-05-01', date '2026-11-01', interval '1 month') AS m
),
signups AS (
    SELECT signup_month AS month, count(*) AS new_signups
    FROM marts.dim_workspace
    WHERE NOT is_internal
    GROUP BY 1
),
paying AS (
    SELECT m.month, count(DISTINCT p.workspace_id) AS paying_ws, sum(p.mrr_usd) AS mrr_usd
    FROM months m
    JOIN marts.workspace_plan_periods p
      ON p.valid_from <= m.month_end AND p.valid_to > m.month_end
    WHERE p.is_paid
    GROUP BY m.month
),
usage AS (
    -- #22: run counts come from enrich_runs (via fct_runs), never from 'enrich_run' events.
    SELECT run_month AS month,
           count(DISTINCT workspace_id) AS active_ws,
           count(*) AS runs,
           count(*) FILTER (WHERE NOT is_free_repeat) AS runs_executed
    FROM marts.fct_runs
    WHERE NOT is_internal
    GROUP BY 1
),
user_activity AS (
    SELECT r.user_id, r.run_month AS month
    FROM marts.fct_runs r
    WHERE NOT r.is_internal
    UNION
    SELECT e.user_id, date_trunc('month', e.at)::date
    FROM staging.stg_product_events e
    JOIN marts.dim_workspace w ON w.workspace_id = e.workspace_id
    WHERE NOT w.is_internal
),
users AS (
    SELECT month, count(DISTINCT user_id) AS active_users
    FROM user_activity
    GROUP BY month
)
SELECT
    m.month,
    coalesce(s.new_signups, 0) AS new_signups,
    sum(coalesce(s.new_signups, 0)) OVER (ORDER BY m.month) AS total_workspaces,
    coalesce(p.paying_ws, 0) AS paying_ws_month_end,
    round(coalesce(p.mrr_usd, 0), 2) AS mrr_month_end_usd,
    -- NULL, not 0, before usage data starts.
    CASE WHEN m.month >= date '2026-09-01' THEN coalesce(u.active_ws, 0) END AS active_ws,
    CASE WHEN m.month >= date '2026-09-01' THEN coalesce(u.runs, 0) END AS runs,
    CASE WHEN m.month >= date '2026-09-01' THEN coalesce(u.runs_executed, 0) END AS runs_executed,
    CASE WHEN m.month >= date '2026-09-01' THEN coalesce(us.active_users, 0) END AS active_users
FROM months m
LEFT JOIN signups s ON s.month = m.month
LEFT JOIN paying p ON p.month = m.month
LEFT JOIN usage u ON u.month = m.month
LEFT JOIN users us ON us.month = m.month;
