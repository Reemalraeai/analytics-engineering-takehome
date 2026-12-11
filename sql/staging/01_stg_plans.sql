-- staging.stg_plans: one row per plan, typed.
-- Fixes: none (clean in profiling); only types.

CREATE TABLE staging.stg_plans AS
SELECT
    plan,
    usd_per_credit::numeric AS usd_per_credit,
    _source_file,
    _line_no
FROM raw.plans;
