-- marts.monthly_revenue: revenue, provider cost and margin per workspace and month, Sep-Nov 2026
-- (the months with usage data). Feeds Q3.
--
-- Subscription revenue: each billing month that starts in the calendar month while the
-- subscription is active counts once: the invoice amount for monthly plans, amount / 12
-- for each of the 12 months an annual invoice covers. "While active": a billing month
-- that starts at or after ended_at is not counted (#4, decision 20).
--   subscription_revenue_usd = paid invoices (earned and collected)
--   sub_billed_failed_usd    = failed invoices (billed, not collected)
--   sub_refunded_usd         = refunded invoices (collected, then given back)
-- #29: void re-issues are excluded.
-- Credit revenue: from fct_runs, in the month of the run (charges and later refunds both).
-- Provider cost: cost_usd of calls on our keys, in the month of the call.
-- Segment: internal (#3), paying (a paid period overlaps the month), or free.

CREATE TABLE marts.monthly_revenue AS
WITH months AS (
    SELECT m::date AS month
    FROM generate_series(date '2026-09-01', date '2026-11-01', interval '1 month') AS m
),
invoice_slices AS (
    SELECT
        i.workspace_id,
        i.status,
        CASE s.billing_period WHEN 'annual' THEN i.amount / 12 ELSE i.amount END AS slice_usd,
        i.period_start + k * interval '1 month' AS slice_start,
        s.ended_at
    FROM staging.stg_invoices i
    JOIN staging.stg_subscriptions s ON s.subscription_id = i.subscription_id
    CROSS JOIN LATERAL generate_series(0, CASE s.billing_period WHEN 'annual' THEN 11 ELSE 0 END) AS k
    -- #29: void invoices are re-issues, not revenue.
    WHERE i.status <> 'void'
),
subscription AS (
    SELECT
        workspace_id,
        date_trunc('month', slice_start)::date AS month,
        sum(slice_usd) FILTER (WHERE status = 'paid')     AS paid_usd,
        sum(slice_usd) FILTER (WHERE status = 'failed')   AS failed_usd,
        sum(slice_usd) FILTER (WHERE status = 'refunded') AS refunded_usd
    FROM invoice_slices
    -- Only while active (decision 20).
    WHERE slice_start < coalesce(ended_at, timestamptz 'infinity')
    GROUP BY 1, 2
),
credits AS (
    SELECT workspace_id, run_month AS month, sum(credit_revenue_usd) AS credit_revenue_usd
    FROM marts.fct_runs
    GROUP BY 1, 2
),
cost AS (
    SELECT workspace_id, call_month AS month, sum(cost_usd) AS provider_cost_usd
    FROM marts.fct_quota_calls
    GROUP BY 1, 2
),
paid_months AS (
    SELECT DISTINCT p.workspace_id, m.month
    FROM marts.workspace_plan_periods p
    JOIN months m
      ON p.valid_from < m.month + interval '1 month'
     AND p.valid_to > m.month
    WHERE p.is_paid
),
base AS (
    -- Every workspace in every month it existed.
    SELECT w.workspace_id, w.is_internal, m.month
    FROM marts.dim_workspace w
    JOIN months m ON w.created_at < m.month + interval '1 month'
)
SELECT
    b.workspace_id,
    b.month,
    CASE WHEN b.is_internal THEN 'internal'
         WHEN pm.workspace_id IS NOT NULL THEN 'paying'
         ELSE 'free' END AS segment,
    coalesce(s.paid_usd, 0) AS subscription_revenue_usd,
    coalesce(s.failed_usd, 0) AS sub_billed_failed_usd,
    coalesce(s.refunded_usd, 0) AS sub_refunded_usd,
    coalesce(c.credit_revenue_usd, 0) AS credit_revenue_usd,
    coalesce(s.paid_usd, 0) + coalesce(c.credit_revenue_usd, 0) AS total_revenue_usd,
    coalesce(k.provider_cost_usd, 0) AS provider_cost_usd,
    coalesce(s.paid_usd, 0) + coalesce(c.credit_revenue_usd, 0) - coalesce(k.provider_cost_usd, 0) AS margin_usd
FROM base b
LEFT JOIN subscription s ON s.workspace_id = b.workspace_id AND s.month = b.month
LEFT JOIN credits c ON c.workspace_id = b.workspace_id AND c.month = b.month
LEFT JOIN cost k ON k.workspace_id = b.workspace_id AND k.month = b.month
LEFT JOIN paid_months pm ON pm.workspace_id = b.workspace_id AND pm.month = b.month;
