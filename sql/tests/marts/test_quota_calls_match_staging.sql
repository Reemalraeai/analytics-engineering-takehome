-- Quota calls per provider and month in q2_quota_monthly equal a direct count from staging:
-- calls on our keys (managed) that returned HTTP 200 (DATA.md), one row per call ID (#18).

WITH direct AS (
    SELECT provider, date_trunc('month', called_at)::date AS month, count(*) AS calls
    FROM staging.stg_provider_calls
    WHERE key_type = 'managed' AND http_status = 200
    GROUP BY 1, 2
)
SELECT coalesce(d.provider, q.provider) AS provider,
       coalesce(d.month, q.month) AS month,
       d.calls AS direct_count,
       q.quota_calls AS marts_count
FROM direct d
FULL JOIN marts.q2_quota_monthly q ON q.provider = d.provider AND q.month = d.month
WHERE d.calls IS DISTINCT FROM q.quota_calls;
