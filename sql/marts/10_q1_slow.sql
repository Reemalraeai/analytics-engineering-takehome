-- Q1 "Customers say enrichment is slow. Is it?"
-- Population: customer runs only (fct_runs.is_customer_run): not internal (#3) and not
-- free repeats (no work was done, decision on free repeats).
-- Timing (decision 43):
--   queue_wait_s: every customer run (#10: clamped at 0).
--   processing_s, duration_s: succeeded and failed runs only. Abandoned runs have no end
--   (#9, decision 23); cancelled runs ended when the user stopped them.
-- Outcome rates: failed and abandoned both count as failures (decision 23).
-- Weeks start on Monday. Data runs 2026-09-01 (a Tuesday) to 2026-11-30 (a Monday), so the
-- first and last weeks are partial; days_in_data says how many days each week has.

-- Product changelog from DATA.md, drawn on the Q1 charts.
CREATE TABLE marts.q1_changelog AS
SELECT d::date AS change_date, change
FROM (VALUES
    ('2026-09-08', 'faster dashboard tables'),
    ('2026-10-01', 'new pricing page (prices unchanged)'),
    ('2026-10-15', 'phone number enrichment launched'),
    ('2026-11-03', 'CRM list views redesigned'),
    ('2026-11-17', 'dark mode')
) AS t(d, change);

CREATE TABLE marts.q1_weekly_timing AS
SELECT
    run_week AS week_start,
    (least(run_week + 7, date '2026-12-01') - greatest(run_week, date '2026-09-01')) AS days_in_data,
    count(*) AS runs,
    count(*) FILTER (WHERE status IN ('succeeded', 'failed')) AS timed_runs,
    percentile_cont(0.5) WITHIN GROUP (ORDER BY queue_wait_s) AS queue_wait_p50_s,
    percentile_cont(0.9) WITHIN GROUP (ORDER BY queue_wait_s) AS queue_wait_p90_s,
    percentile_cont(0.5) WITHIN GROUP (ORDER BY processing_s) FILTER (WHERE status IN ('succeeded', 'failed')) AS processing_p50_s,
    percentile_cont(0.9) WITHIN GROUP (ORDER BY processing_s) FILTER (WHERE status IN ('succeeded', 'failed')) AS processing_p90_s,
    percentile_cont(0.5) WITHIN GROUP (ORDER BY duration_s)   FILTER (WHERE status IN ('succeeded', 'failed')) AS duration_p50_s,
    percentile_cont(0.9) WITHIN GROUP (ORDER BY duration_s)   FILTER (WHERE status IN ('succeeded', 'failed')) AS duration_p90_s
FROM marts.fct_runs
WHERE is_customer_run
GROUP BY run_week;

CREATE TABLE marts.q1_weekly_outcomes AS
SELECT
    run_week AS week_start,
    (least(run_week + 7, date '2026-12-01') - greatest(run_week, date '2026-09-01')) AS days_in_data,
    count(*) AS runs,
    count(*) FILTER (WHERE status = 'succeeded') AS succeeded,
    count(*) FILTER (WHERE status = 'failed')    AS failed,
    count(*) FILTER (WHERE status = 'cancelled') AS cancelled,
    count(*) FILTER (WHERE status = 'abandoned') AS abandoned,
    round(count(*) FILTER (WHERE status = 'succeeded')::numeric / count(*), 4) AS success_rate,
    round(count(*) FILTER (WHERE status = 'failed')::numeric    / count(*), 4) AS failed_rate,
    round(count(*) FILTER (WHERE status = 'cancelled')::numeric / count(*), 4) AS cancelled_rate,
    round(count(*) FILTER (WHERE status = 'abandoned')::numeric / count(*), 4) AS abandoned_rate
FROM marts.fct_runs
WHERE is_customer_run
GROUP BY run_week;

-- Monthly roll-up of the same measures, for the headline numbers in findings.md.
CREATE TABLE marts.q1_monthly_summary AS
SELECT
    run_month AS month,
    count(*) AS runs,
    percentile_cont(0.5) WITHIN GROUP (ORDER BY queue_wait_s) AS queue_wait_p50_s,
    percentile_cont(0.9) WITHIN GROUP (ORDER BY queue_wait_s) AS queue_wait_p90_s,
    percentile_cont(0.5) WITHIN GROUP (ORDER BY processing_s) FILTER (WHERE status IN ('succeeded', 'failed')) AS processing_p50_s,
    percentile_cont(0.9) WITHIN GROUP (ORDER BY processing_s) FILTER (WHERE status IN ('succeeded', 'failed')) AS processing_p90_s,
    percentile_cont(0.5) WITHIN GROUP (ORDER BY duration_s)   FILTER (WHERE status IN ('succeeded', 'failed')) AS duration_p50_s,
    percentile_cont(0.9) WITHIN GROUP (ORDER BY duration_s)   FILTER (WHERE status IN ('succeeded', 'failed')) AS duration_p90_s,
    round(count(*) FILTER (WHERE status = 'succeeded')::numeric / count(*), 4) AS success_rate,
    round(count(*) FILTER (WHERE status IN ('failed', 'abandoned'))::numeric / count(*), 4) AS failure_rate,
    count(*) FILTER (WHERE status = 'abandoned') AS abandoned
FROM marts.fct_runs
WHERE is_customer_run
GROUP BY run_month;

-- Slowness by attempt, source, row_count bucket and fields requested.
CREATE TABLE marts.q1_slowness_by_dimension AS
WITH dims AS (
    SELECT 'attempt' AS dimension, attempt::text AS value, attempt AS sort_order, r.*
    FROM marts.fct_runs r WHERE is_customer_run
    UNION ALL
    SELECT 'source', source, 0, r.*
    FROM marts.fct_runs r WHERE is_customer_run
    UNION ALL
    SELECT 'row_count_bucket', row_count_bucket,
           CASE row_count_bucket WHEN '1-9' THEN 1 WHEN '10-24' THEN 2 WHEN '25-49' THEN 3
                                 WHEN '50-99' THEN 4 ELSE 5 END, r.*
    FROM marts.fct_runs r WHERE is_customer_run
    UNION ALL
    SELECT 'fields', fields_key, 0, r.*
    FROM marts.fct_runs r WHERE is_customer_run
)
SELECT
    dimension,
    value,
    sort_order,
    count(*) AS runs,
    count(*) FILTER (WHERE status IN ('succeeded', 'failed')) AS timed_runs,
    percentile_cont(0.5) WITHIN GROUP (ORDER BY queue_wait_s) AS queue_wait_p50_s,
    percentile_cont(0.9) WITHIN GROUP (ORDER BY queue_wait_s) AS queue_wait_p90_s,
    percentile_cont(0.5) WITHIN GROUP (ORDER BY processing_s) FILTER (WHERE status IN ('succeeded', 'failed')) AS processing_p50_s,
    percentile_cont(0.9) WITHIN GROUP (ORDER BY processing_s) FILTER (WHERE status IN ('succeeded', 'failed')) AS processing_p90_s,
    percentile_cont(0.5) WITHIN GROUP (ORDER BY duration_s)   FILTER (WHERE status IN ('succeeded', 'failed')) AS duration_p50_s,
    percentile_cont(0.9) WITHIN GROUP (ORDER BY duration_s)   FILTER (WHERE status IN ('succeeded', 'failed')) AS duration_p90_s,
    round(count(*) FILTER (WHERE status IN ('failed', 'abandoned'))::numeric / count(*), 4) AS failure_rate
FROM dims
GROUP BY dimension, value, sort_order;

-- Provider latency and error rates per week, on the calls of customer runs. Both key
-- types are included: 429s hit BYOK keys too, and customers wait either way.
CREATE TABLE marts.q1_provider_weekly AS
SELECT
    c.provider,
    date_trunc('week', c.called_at)::date AS week_start,
    count(*) AS calls,
    percentile_cont(0.5) WITHIN GROUP (ORDER BY c.latency_ms) AS latency_p50_ms,
    percentile_cont(0.9) WITHIN GROUP (ORDER BY c.latency_ms) AS latency_p90_ms,
    round(count(*) FILTER (WHERE c.http_status = 429)::numeric / count(*), 4) AS rate_429,
    round(count(*) FILTER (WHERE c.http_status = 503)::numeric / count(*), 4) AS rate_503
FROM staging.stg_provider_calls c
JOIN marts.fct_runs r ON r.run_id = c.run_id
WHERE r.is_customer_run
GROUP BY 1, 2;
