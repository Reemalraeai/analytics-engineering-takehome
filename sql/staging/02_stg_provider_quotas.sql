-- staging.stg_provider_quotas: monthly call quota per provider, typed.
-- Fixes: none (clean in profiling); only types.

CREATE TABLE staging.stg_provider_quotas AS
SELECT
    provider,
    -- 'YYYY-MM' becomes the first day of that month, so it can be compared with dates.
    (month || '-01')::date AS month,
    monthly_quota_calls::int AS monthly_quota_calls,
    _source_file,
    _line_no
FROM raw.provider_quotas;
