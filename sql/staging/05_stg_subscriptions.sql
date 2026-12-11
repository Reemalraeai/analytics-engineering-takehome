-- staging.stg_subscriptions: one row per subscription, typed.
-- Fixes: none in this table (clean in profiling); blanks to NULL and types.
-- #4 (plan ends at ended_at) is applied in marts using these columns.

CREATE TABLE staging.stg_subscriptions AS
SELECT
    subscription_id,
    workspace_id,
    plan,
    billing_period,
    price_usd::numeric AS price_usd,
    started_at::timestamptz AS started_at,
    -- A blank end means the subscription is still active.
    nullif(ended_at, '')::timestamptz AS ended_at,
    nullif(end_reason, '') AS end_reason,
    _source_file,
    _line_no
FROM raw.subscriptions;
