-- Q3 "Are we losing money on any customers?"
-- Sep-Nov 2026 per workspace, from monthly_revenue (definitions there).
-- Margin = subscription revenue (paid invoices) + credit revenue - provider cost.
-- Usage margin = credit revenue - provider cost: whether usage pays for itself before the
-- subscription is counted.
-- Segment over the whole window: internal (#3), paying (paid in any month), or free.

CREATE TABLE marts.q3_workspace_margin AS
WITH totals AS (
    SELECT
        workspace_id,
        CASE WHEN bool_or(segment = 'internal') THEN 'internal'
             WHEN bool_or(segment = 'paying') THEN 'paying'
             ELSE 'free' END AS segment,
        sum(subscription_revenue_usd) AS subscription_revenue_usd,
        sum(sub_billed_failed_usd) AS sub_billed_failed_usd,
        sum(sub_refunded_usd) AS sub_refunded_usd,
        sum(credit_revenue_usd) AS credit_revenue_usd,
        sum(total_revenue_usd) AS total_revenue_usd,
        sum(provider_cost_usd) AS provider_cost_usd,
        sum(margin_usd) AS margin_usd
    FROM marts.monthly_revenue
    GROUP BY workspace_id
),
plans AS (
    -- Paid plans held at any time in the window.
    SELECT workspace_id, string_agg(DISTINCT plan || ' ' || billing_period, ', ') AS paid_plans
    FROM marts.workspace_plan_periods
    WHERE is_paid
      AND valid_from < timestamptz '2026-12-01 00:00:00+00'
      AND valid_to > timestamptz '2026-09-01 00:00:00+00'
    GROUP BY workspace_id
)
SELECT
    t.workspace_id,
    w.name,
    t.segment,
    w.byok,
    p.paid_plans,
    round(t.subscription_revenue_usd, 2) AS subscription_revenue_usd,
    round(t.sub_billed_failed_usd, 2) AS sub_billed_failed_usd,
    round(t.sub_refunded_usd, 2) AS sub_refunded_usd,
    round(t.credit_revenue_usd, 2) AS credit_revenue_usd,
    round(t.total_revenue_usd, 2) AS total_revenue_usd,
    round(t.provider_cost_usd, 2) AS provider_cost_usd,
    round(t.margin_usd, 2) AS margin_usd,
    t.margin_usd < 0 AS is_negative_margin,
    -- Usage alone: credit revenue against provider cost, without the subscription.
    round(t.credit_revenue_usd - t.provider_cost_usd, 2) AS usage_margin_usd,
    t.credit_revenue_usd - t.provider_cost_usd < 0 AS is_negative_usage_margin
FROM totals t
JOIN marts.dim_workspace w ON w.workspace_id = t.workspace_id
LEFT JOIN plans p ON p.workspace_id = t.workspace_id;

CREATE TABLE marts.q3_segment_summary AS
SELECT
    segment,
    count(*) AS workspaces,
    count(*) FILTER (WHERE is_negative_margin) AS negative_margin_workspaces,
    sum(subscription_revenue_usd) AS subscription_revenue_usd,
    sum(credit_revenue_usd) AS credit_revenue_usd,
    sum(total_revenue_usd) AS total_revenue_usd,
    sum(provider_cost_usd) AS provider_cost_usd,
    sum(margin_usd) AS margin_usd,
    coalesce(sum(margin_usd) FILTER (WHERE is_negative_margin), 0) AS negative_margin_usd,
    count(*) FILTER (WHERE is_negative_usage_margin) AS negative_usage_margin_workspaces,
    sum(usage_margin_usd) AS usage_margin_usd
FROM marts.q3_workspace_margin
GROUP BY segment;
