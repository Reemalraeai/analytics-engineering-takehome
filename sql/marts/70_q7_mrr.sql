-- Q7 "What's our MRR, how is it moving, and where are we leaking revenue?"
-- MRR = monthly plans at price, annual at price / 12 (workspace_plan_periods). Customers only:
-- internal workspaces have mrr_usd = 0 and no subscription (#3).
-- MRR at an instant t = sum of paid periods with valid_from <= t < valid_to.
-- Month m runs from its first instant (exclusive) to the next month's first instant
-- (inclusive), so an event exactly at a month boundary moves the MRR of the month that
-- ends there. That keeps mrr_start + movements = mrr_end exact (test_mrr_bridge).
-- Movements per subscription:
--   new          first subscription of a workspace
--   reactivation a subscription after an earlier cancellation
--   expansion    replaces an 'upgraded' subscription at the same instant; delta = new - old MRR
--   contraction  the same, when the delta is negative
--   churn        cancellation (#4: the plan ends at ended_at, decision 20)

CREATE TABLE marts.q7_mrr_movements AS
WITH subs AS (
    SELECT s.*, CASE s.billing_period WHEN 'annual' THEN s.price_usd / 12 ELSE s.price_usd END AS mrr
    FROM staging.stg_subscriptions s
    JOIN staging.stg_workspaces w ON w.workspace_id = s.workspace_id
    WHERE NOT w.is_internal
),
replaced AS (
    SELECT n.subscription_id, o.plan AS old_plan, o.mrr AS old_mrr
    FROM subs n
    JOIN subs o
      ON o.workspace_id = n.workspace_id
     AND o.end_reason = 'upgraded'
     AND o.ended_at = n.started_at
),
events AS (
    SELECT
        n.subscription_id,
        n.workspace_id,
        n.started_at AS event_at,
        CASE
            WHEN r.subscription_id IS NOT NULL AND n.mrr >= r.old_mrr THEN 'expansion'
            WHEN r.subscription_id IS NOT NULL THEN 'contraction'
            WHEN EXISTS (SELECT 1 FROM subs p WHERE p.workspace_id = n.workspace_id
                           AND p.end_reason = 'cancelled' AND p.ended_at <= n.started_at) THEN 'reactivation'
            ELSE 'new'
        END AS movement,
        r.old_plan AS plan_from,
        n.plan || ' ' || n.billing_period AS plan_to,
        n.mrr - coalesce(r.old_mrr, 0) AS mrr_delta
    FROM subs n
    LEFT JOIN replaced r ON r.subscription_id = n.subscription_id
    UNION ALL
    SELECT subscription_id, workspace_id, ended_at, 'churn',
           plan || ' ' || billing_period, NULL, -mrr
    FROM subs
    WHERE end_reason = 'cancelled'
)
SELECT
    subscription_id,
    movement,
    -- (month start, month end]: subtracting 1 microsecond puts a boundary event in the
    -- month that ends at it.
    date_trunc('month', event_at - interval '1 microsecond')::date AS month,
    workspace_id,
    event_at,
    plan_from,
    plan_to,
    mrr_delta
FROM events;

CREATE TABLE marts.q7_mrr_monthly AS
WITH months AS (
    SELECT m::date AS month, m AS month_start, m + interval '1 month' AS month_end
    FROM generate_series(timestamptz '2026-06-01 00:00:00+00', timestamptz '2026-11-01 00:00:00+00', interval '1 month') AS m
),
mrr_at AS (
    SELECT
        m.month,
        coalesce(sum(p.mrr_usd) FILTER (WHERE p.valid_from <= m.month_start AND p.valid_to > m.month_start), 0) AS mrr_start,
        coalesce(sum(p.mrr_usd) FILTER (WHERE p.valid_from <= m.month_end AND p.valid_to > m.month_end), 0) AS mrr_end,
        count(DISTINCT p.workspace_id) FILTER (WHERE p.valid_from <= m.month_end AND p.valid_to > m.month_end) AS paying_ws_end
    FROM months m
    LEFT JOIN marts.workspace_plan_periods p ON p.is_paid
    GROUP BY m.month
),
moves AS (
    SELECT
        month,
        sum(mrr_delta) FILTER (WHERE movement = 'new') AS new_mrr,
        sum(mrr_delta) FILTER (WHERE movement = 'reactivation') AS reactivation_mrr,
        sum(mrr_delta) FILTER (WHERE movement = 'expansion') AS expansion_mrr,
        -sum(mrr_delta) FILTER (WHERE movement = 'contraction') AS contraction_mrr,
        -sum(mrr_delta) FILTER (WHERE movement = 'churn') AS churn_mrr,
        count(*) FILTER (WHERE movement = 'new') AS new_subs,
        count(*) FILTER (WHERE movement = 'expansion') AS upgrades,
        count(*) FILTER (WHERE movement = 'churn') AS cancellations
    FROM marts.q7_mrr_movements
    GROUP BY month
)
SELECT
    a.month,
    round(a.mrr_start, 2) AS mrr_start_usd,
    round(coalesce(v.new_mrr, 0), 2) AS new_usd,
    round(coalesce(v.reactivation_mrr, 0), 2) AS reactivation_usd,
    round(coalesce(v.expansion_mrr, 0), 2) AS expansion_usd,
    round(coalesce(v.contraction_mrr, 0), 2) AS contraction_usd,
    round(coalesce(v.churn_mrr, 0), 2) AS churn_usd,
    round(a.mrr_end - a.mrr_start, 2) AS net_change_usd,
    round(a.mrr_end, 2) AS mrr_end_usd,
    a.paying_ws_end,
    coalesce(v.new_subs, 0) AS new_subscriptions,
    coalesce(v.upgrades, 0) AS upgrades,
    coalesce(v.cancellations, 0) AS cancellations
FROM mrr_at a
LEFT JOIN moves v ON v.month = a.month;

-- Leakage: one row per leaking item. Two kinds, never added together:
--   lost_revenue: money billed and not kept (failed invoices, refunded invoices).
--   cost_or_risk: provider cost we carry without revenue, or credits that could be disputed.
CREATE TABLE marts.q7_leakage_items AS
WITH list_price AS (
    -- Monthly list price per plan, for context only.
    SELECT plan, min(price_usd) AS monthly_price_usd
    FROM staging.stg_subscriptions
    WHERE billing_period = 'monthly'
    GROUP BY plan
)
-- Failed invoices: billed, not collected. still_active = the subscription is still active.
SELECT
    'failed_invoice' AS category,
    'lost_revenue' AS leakage_type,
    i.invoice_id AS item_id,
    i.workspace_id,
    i.amount AS amount_usd,
    'invoice amount' AS amount_basis,
    (s.ended_at IS NULL OR s.ended_at > timestamptz '2026-12-01 00:00:00+00') AS still_active,
    NULL::bigint AS credits,
    NULL::numeric AS list_mrr_usd,
    s.plan || ' ' || s.billing_period || ', period ' || i.period_start::date AS detail
FROM staging.stg_invoices i
JOIN staging.stg_subscriptions s ON s.subscription_id = i.subscription_id
WHERE i.status = 'failed'

UNION ALL
-- Refunded invoices: collected, then given back.
SELECT 'refunded_invoice', 'lost_revenue', i.invoice_id, i.workspace_id, i.amount,
       'invoice amount',
       (s.ended_at IS NULL OR s.ended_at > timestamptz '2026-12-01 00:00:00+00'),
       NULL, NULL,
       s.plan || ' ' || s.billing_period || ', period ' || i.period_start::date
FROM staging.stg_invoices i
JOIN staging.stg_subscriptions s ON s.subscription_id = i.subscription_id
WHERE i.status = 'refunded'

UNION ALL
-- #12: credits charged on failed or cancelled runs. Kept as legitimate partial charges
-- (decision 25), but revenue a customer could dispute. Free-plan runs are valued at 0.
SELECT 'credits_on_failed_cancelled_runs', 'cost_or_risk', r.run_id, r.workspace_id,
       r.credit_revenue_usd, 'net credits x plan usd_per_credit at run time',
       NULL, r.net_credits, NULL,
       r.status || ' run on ' || r.plan_at_run || ' plan'
FROM marts.fct_runs r
WHERE r.status IN ('failed', 'cancelled')
  AND r.credits_charged > 0
  AND NOT r.is_internal

UNION ALL
-- #11: credits reserved on abandoned runs and never charged or released.
SELECT 'unsettled_reserves', 'cost_or_risk', r.run_id, r.workspace_id,
       r.unsettled_reserve_credits * coalesce(r.usd_per_credit_at_run, 0),
       'reserved credits x plan usd_per_credit at run time',
       NULL, r.unsettled_reserve_credits, NULL,
       r.status || ' run on ' || r.plan_at_run || ' plan'
FROM marts.fct_runs r
WHERE r.unsettled_reserve_credits > 0
  AND NOT r.is_internal

UNION ALL
-- #3: internal workspaces on a paid plan with no subscription: their actual provider cost,
-- Sep-Nov. The list MRR of the plan they show is context only.
SELECT 'internal_provider_cost', 'cost_or_risk', w.workspace_id, w.workspace_id,
       coalesce((SELECT sum(q.cost_usd) FROM marts.fct_quota_calls q WHERE q.workspace_id = w.workspace_id), 0),
       'provider cost of calls on our keys, Sep-Nov',
       NULL,
       (SELECT sum(r.net_credits) FROM marts.fct_runs r WHERE r.workspace_id = w.workspace_id),
       lp.monthly_price_usd,
       w.name || ', shows plan ' || w.plan_current || ', no subscription'
FROM marts.dim_workspace w
LEFT JOIN list_price lp ON lp.plan = w.plan_current
WHERE w.is_internal AND w.plan_current <> 'free'

UNION ALL
-- #4: workspaces that cancelled but still show a paid plan: provider cost of their usage
-- after cancellation (they are on free since ended_at). Credits used after cancellation as context.
SELECT 'usage_after_cancellation', 'cost_or_risk', w.workspace_id, w.workspace_id,
       coalesce((SELECT sum(q.cost_usd) FROM marts.fct_quota_calls q
                 WHERE q.workspace_id = w.workspace_id AND q.called_at >= w.cancelled_at), 0),
       'provider cost of calls on our keys after cancellation',
       NULL,
       coalesce((SELECT sum(r.net_credits) FROM marts.fct_runs r
                 WHERE r.workspace_id = w.workspace_id AND r.created_at >= w.cancelled_at), 0),
       lp.monthly_price_usd,
       'cancelled ' || w.cancelled_at::date || ', still shows plan ' || w.plan_current
FROM marts.dim_workspace w
LEFT JOIN list_price lp ON lp.plan = w.plan_current
WHERE w.plan_shows_paid_after_cancel;

CREATE TABLE marts.q7_leakage_summary AS
SELECT
    category,
    leakage_type,
    count(*) AS items,
    -- Only invoices have a subscription status; NULL for the other categories.
    CASE WHEN bool_or(still_active IS NOT NULL) THEN count(*) FILTER (WHERE still_active) END AS items_still_active,
    round(sum(amount_usd), 2) AS amount_usd,
    sum(credits) AS credits
FROM marts.q7_leakage_items
GROUP BY category, leakage_type;

-- Totals per leakage type. There is deliberately no grand total: lost revenue and
-- cost or risk are different things.
CREATE TABLE marts.q7_leakage_by_type AS
SELECT
    leakage_type,
    count(DISTINCT category) AS categories,
    count(*) AS items,
    round(sum(amount_usd), 2) AS amount_usd
FROM marts.q7_leakage_items
GROUP BY leakage_type;
