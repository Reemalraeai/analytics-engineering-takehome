-- Subscription revenue per workspace, Sep-Nov 2026, reconciles with invoices.
-- Expected, from subscriptions alone: every billing month that starts in the window while
-- the subscription is active, at price per month (monthly) or price / 12 (annual).
-- Billing month anchors:
--   monthly: the first at started_at, then the same day each month with the day capped
--            at 28 (billing policy, see "Not problems" in data_problems.md);
--   annual:  started_at + k months, the same slices monthly_revenue uses.
-- Actual, from invoices (monthly_revenue): paid + failed + refunded (void excluded, #29).
-- So every billing month is invoiced once, and every invoiced dollar is either revenue
-- (paid), billed but not collected (failed) or given back (refunded).

WITH anchors AS (
    SELECT
        s.workspace_id,
        CASE s.billing_period WHEN 'annual' THEN s.price_usd / 12 ELSE s.price_usd END AS month_price,
        CASE
            WHEN s.billing_period = 'annual' OR k = 0 THEN s.started_at + k * interval '1 month'
            -- Month k, day min(start day, 28), same time of day as the start.
            ELSE date_trunc('month', s.started_at) + k * interval '1 month'
                 + (least(extract(day FROM s.started_at)::int, 28) - 1) * interval '1 day'
                 + (s.started_at - date_trunc('day', s.started_at))
        END AS anchor,
        s.ended_at
    FROM staging.stg_subscriptions s
    CROSS JOIN generate_series(0, 24) AS k
),
expected AS (
    SELECT workspace_id, sum(month_price) AS usd
    FROM anchors
    WHERE anchor >= timestamptz '2026-09-01 00:00:00+00'
      AND anchor <  timestamptz '2026-12-01 00:00:00+00'
      AND anchor < coalesce(ended_at, timestamptz 'infinity')
    GROUP BY workspace_id
),
actual AS (
    SELECT workspace_id,
           sum(subscription_revenue_usd + sub_billed_failed_usd + sub_refunded_usd) AS usd
    FROM marts.monthly_revenue
    GROUP BY workspace_id
    HAVING sum(subscription_revenue_usd + sub_billed_failed_usd + sub_refunded_usd) <> 0
)
SELECT coalesce(e.workspace_id, a.workspace_id) AS workspace_id,
       round(e.usd, 2) AS expected_from_subscriptions,
       round(a.usd, 2) AS invoiced
FROM expected e
FULL JOIN actual a ON a.workspace_id = e.workspace_id
WHERE abs(coalesce(e.usd, 0) - coalesce(a.usd, 0)) > 0.01;
