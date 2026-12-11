-- Q2 "Who is eating our provider quota, and are we going to run out?"
-- Quota calls = managed key + HTTP 200, deduplicated (#18), from fct_quota_calls.
-- #3: internal workspaces count against quota and appear as their own group (decision 19).
-- #19: up to 150 calls of 2026-11-02/03 are missing, so November is under-counted by at most 150.

-- Calls per provider and month against the quota. active_from is the first day the
-- provider had quota calls in that month: phone providers (e, f) start on 2026-10-15,
-- the launch date, so their October daily rate uses 17 days, not 31.
CREATE TABLE marts.q2_quota_monthly AS
WITH monthly AS (
    SELECT provider, call_month AS month, count(*) AS quota_calls, min(call_date) AS first_call_date
    FROM marts.fct_quota_calls
    GROUP BY 1, 2
)
SELECT
    m.provider,
    m.month,
    m.quota_calls,
    q.monthly_quota_calls AS quota,
    round(100.0 * m.quota_calls / q.monthly_quota_calls, 1) AS pct_of_quota,
    m.first_call_date AS active_from,
    ((m.month + interval '1 month')::date - m.first_call_date) AS active_days,
    round(m.quota_calls::numeric / ((m.month + interval '1 month')::date - m.first_call_date), 2) AS daily_rate
FROM monthly m
JOIN staging.stg_provider_quotas q ON q.provider = m.provider AND q.month = m.month;

-- November, day by day: cumulative calls against the November quota.
CREATE TABLE marts.q2_nov_daily_cumulative AS
WITH daily AS (
    SELECT provider, call_date, count(*) AS quota_calls
    FROM marts.fct_quota_calls
    WHERE call_month = date '2026-11-01'
    GROUP BY 1, 2
),
cum AS (
    SELECT
        d.provider,
        d.call_date,
        d.quota_calls,
        sum(d.quota_calls) OVER (PARTITION BY d.provider ORDER BY d.call_date) AS cumulative_calls,
        q.monthly_quota_calls AS quota
    FROM daily d
    JOIN staging.stg_provider_quotas q ON q.provider = d.provider AND q.month = date '2026-11-01'
)
SELECT
    provider,
    call_date,
    quota_calls,
    cumulative_calls,
    quota,
    round(100.0 * cumulative_calls / quota, 1) AS pct_of_quota,
    cumulative_calls > quota AS over_quota
FROM cum;

-- Top quota users, Sep-Nov: the top 10 customer workspaces by name, internal workspaces
-- as one labelled group, and every other customer as one group.
CREATE TABLE marts.q2_top_workspaces AS
WITH per_ws AS (
    SELECT
        q.workspace_id,
        q.is_internal,
        count(*) AS quota_calls,
        count(*) FILTER (WHERE q.call_month = date '2026-11-01') AS nov_quota_calls
    FROM marts.fct_quota_calls q
    GROUP BY 1, 2
),
ranked AS (
    SELECT p.*, row_number() OVER (ORDER BY p.quota_calls DESC, p.workspace_id) AS rnk
    FROM per_ws p
    WHERE NOT p.is_internal
),
grouped AS (
    SELECT r.rnk AS sort_order, r.workspace_id || ' ' || w.name AS group_label, 'customer' AS group_type,
           1 AS workspaces, r.quota_calls, r.nov_quota_calls
    FROM ranked r
    JOIN marts.dim_workspace w ON w.workspace_id = r.workspace_id
    WHERE r.rnk <= 10
    UNION ALL
    SELECT 11, 'internal (' || count(*) || ' workspaces)', 'internal',
           count(*), sum(quota_calls), sum(nov_quota_calls)
    FROM per_ws WHERE is_internal
    UNION ALL
    SELECT 12, 'other customers (' || count(*) || ' workspaces)', 'other_customers',
           count(*), sum(quota_calls), sum(nov_quota_calls)
    FROM ranked WHERE rnk > 10
)
SELECT
    sort_order,
    group_label,
    group_type,
    workspaces,
    quota_calls,
    round(100.0 * quota_calls / sum(quota_calls) OVER (), 1) AS share_pct,
    nov_quota_calls,
    round(100.0 * nov_quota_calls / sum(nov_quota_calls) OVER (), 1) AS nov_share_pct
FROM grouped;

-- December forecast per provider (decision 44).
--   runrate_forecast: November's daily rate x 31.
--   trend_forecast:   a straight line through each month's daily rate, placed at the
--                     middle of the days it covers, extended to the middle of December, x 31.
--   forecast_calls:   the higher of the two; over_quota compares it with the December quota.
-- Phone providers (e, f) have only Oct 15-31 and November (about 1.5 months): low_confidence.
CREATE TABLE marts.q2_dec_forecast AS
WITH points AS (
    SELECT
        provider,
        month,
        daily_rate,
        -- Middle of the active days, in days since 2026-09-01.
        (active_from - date '2026-09-01') + active_days / 2.0 AS x_day
    FROM marts.q2_quota_monthly
),
fit AS (
    SELECT
        provider,
        count(*) AS months_in_trend,
        regr_slope(daily_rate, x_day) AS slope_per_day,
        regr_intercept(daily_rate, x_day) AS intercept
    FROM points
    GROUP BY provider
),
nov AS (
    SELECT provider, daily_rate AS nov_daily_rate, quota_calls AS nov_quota_calls, quota AS nov_quota
    FROM marts.q2_quota_monthly
    WHERE month = date '2026-11-01'
),
crossed AS (
    SELECT provider, min(call_date) AS nov_quota_crossed_on
    FROM marts.q2_nov_daily_cumulative
    WHERE over_quota
    GROUP BY provider
),
calc AS (
    SELECT
        f.provider,
        f.months_in_trend,
        f.months_in_trend < 3 AS low_confidence,
        n.nov_quota_calls,
        n.nov_quota,
        c.nov_quota_crossed_on,
        n.nov_daily_rate,
        round(n.nov_daily_rate * 31) AS runrate_forecast,
        -- Middle of December = 91 days (Sep-Nov) + 15.5 days after 2026-09-01.
        -- regr_* return double precision; numeric keeps round() and the comparisons exact.
        round((greatest(f.intercept + f.slope_per_day * 106.5, 0) * 31)::numeric) AS trend_forecast,
        q.monthly_quota_calls AS dec_quota
    FROM fit f
    JOIN nov n ON n.provider = f.provider
    LEFT JOIN crossed c ON c.provider = f.provider
    JOIN staging.stg_provider_quotas q ON q.provider = f.provider AND q.month = date '2026-12-01'
)
SELECT
    calc.*,
    greatest(runrate_forecast, trend_forecast) AS forecast_calls,
    round(100.0 * greatest(runrate_forecast, trend_forecast) / dec_quota, 1) AS forecast_pct_of_quota,
    greatest(runrate_forecast, trend_forecast) > dec_quota AS over_quota
FROM calc;
