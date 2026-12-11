-- marts.fct_runs: one row per enrichment run, with its plan, credits, calls and cost.
-- Statuses come cleaned from staging (#7, #8, #9: abandoned); times from staging (#10, decision 27).
-- #11: unsettled reserves (reserve with no charge or release) are kept as their own column.
-- #12: charges on failed / cancelled runs are kept as charged (decision 25).
-- #19: has_call_gap marks runs next to missing calls; credits come from the ledger.
-- Credit revenue = (charged - refunded) x usd_per_credit of the plan at run time.
-- Free plan = 0 (usd_per_credit is 0), BYOK = no ledger rows, internal (#3) = 0: not customers.

CREATE TABLE marts.fct_runs AS
WITH ledger AS (
    SELECT
        run_id,
        sum(credits) FILTER (WHERE kind = 'reserve') AS reserved,
        sum(credits) FILTER (WHERE kind = 'charge')  AS charged,
        sum(credits) FILTER (WHERE kind = 'release') AS released,
        sum(credits) FILTER (WHERE kind = 'refund')  AS refunded
    FROM staging.stg_credit_ledger
    GROUP BY run_id
),
calls AS (
    SELECT
        run_id,
        count(*) AS n_calls,
        count(*) FILTER (WHERE key_type = 'managed' AND http_status = 200) AS n_quota_calls,
        -- Cost is 0 for BYOK and non-200 calls, so this is the cost on our keys.
        coalesce(sum(cost_usd) FILTER (WHERE key_type = 'managed'), 0) AS provider_cost_usd
    FROM staging.stg_provider_calls
    GROUP BY run_id
),
runs AS (
    SELECT
        r.*,
        w.is_internal,
        w.byok,
        pp.plan AS plan_at_run,
        pl.usd_per_credit AS usd_per_credit_at_run,
        coalesce(l.reserved, 0) AS credits_reserved,
        coalesce(l.charged, 0)  AS credits_charged,
        coalesce(l.released, 0) AS credits_released,
        coalesce(l.refunded, 0) AS credits_refunded,
        -- #11: reserved but never charged or released (all abandoned runs).
        CASE WHEN l.reserved IS NOT NULL AND l.charged IS NULL AND l.released IS NULL
             THEN l.reserved ELSE 0 END AS unsettled_reserve_credits,
        coalesce(c.n_calls, 0) AS n_calls,
        coalesce(c.n_quota_calls, 0) AS n_quota_calls,
        coalesce(c.provider_cost_usd, 0) AS provider_cost_usd
    FROM staging.stg_enrich_runs r
    JOIN staging.stg_workspaces w ON w.workspace_id = r.workspace_id
    -- #4: plan at the time the run was submitted, from subscriptions.
    LEFT JOIN marts.workspace_plan_periods pp
           ON pp.workspace_id = r.workspace_id
          AND r.created_at >= pp.valid_from AND r.created_at < pp.valid_to
    LEFT JOIN staging.stg_plans pl ON pl.plan = pp.plan
    LEFT JOIN ledger l ON l.run_id = r.run_id
    LEFT JOIN calls c ON c.run_id = r.run_id
)
SELECT
    run_id,
    workspace_id,
    user_id,
    is_internal,
    byok,
    plan_at_run,
    usd_per_credit_at_run,
    source,
    status,
    attempt,
    row_count,
    CASE
        WHEN row_count < 10  THEN '1-9'
        WHEN row_count < 25  THEN '10-24'
        WHEN row_count < 50  THEN '25-49'
        WHEN row_count < 100 THEN '50-99'
        ELSE '100+'
    END AS row_count_bucket,
    -- Fields in a fixed order, so the same set always gives the same key.
    array_to_string(ARRAY(SELECT f FROM unnest(fields) AS f ORDER BY f), '+') AS fields_key,
    'phone' = ANY(fields) AS has_phone,
    created_at,
    date_trunc('week', created_at)::date AS run_week,
    date_trunc('month', created_at)::date AS run_month,
    queue_wait_s,
    processing_s,
    duration_s,
    clock_skew,
    is_free_repeat,
    -- Q1 population: customer runs that actually executed.
    (NOT is_internal AND NOT is_free_repeat) AS is_customer_run,
    has_call_gap,
    credits_reserved,
    credits_charged,
    credits_released,
    credits_refunded,
    -- #12: charges on failed / cancelled runs are kept as charged, whatever the status
    -- (decision 25); marts.q7_leakage_items reports them separately.
    credits_charged - credits_refunded AS net_credits,
    unsettled_reserve_credits,
    CASE WHEN is_internal THEN 0
         ELSE (credits_charged - credits_refunded) * coalesce(usd_per_credit_at_run, 0)
    END AS credit_revenue_usd,
    n_calls,
    n_quota_calls,
    provider_cost_usd
FROM runs;
