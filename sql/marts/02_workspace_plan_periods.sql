-- marts.workspace_plan_periods: each workspace's plan over time, one row per period.
-- #4: built from subscriptions (decision 20): paid from started_at until ended_at, free
--     before the first subscription, between subscriptions and after the last one ends.
--     workspaces.plan and workspace_plan_history are not used: they miss cancellations.
-- #3: internal workspaces have no subscription. They get one period on the plan they show
--     (plan_current), with mrr_usd = 0 and is_paid = false: they are not paying customers.
-- Periods are half-open [valid_from, valid_to); an open period ends at 'infinity'.
-- A workspace's first period starts at least(first_seen_at, first started_at):
--   #43: first_seen_at covers the 2 runs submitted before workspaces.created_at, so they
--        fall in the free period before the first subscription;
--   38 subscriptions start under 1 s before created_at only because subscription
--   timestamps carry no milliseconds (precision artefact, see data_problems.md).

CREATE TABLE marts.workspace_plan_periods AS
WITH paid AS (
    SELECT
        s.workspace_id,
        s.started_at AS valid_from,
        coalesce(s.ended_at, timestamptz 'infinity') AS valid_to,
        s.plan,
        s.subscription_id,
        s.billing_period,
        s.price_usd,
        -- Monthly plans at their price; annual plans at price / 12.
        CASE s.billing_period WHEN 'annual' THEN s.price_usd / 12 ELSE s.price_usd END AS mrr_usd
    FROM staging.stg_subscriptions s
    JOIN staging.stg_workspaces w ON w.workspace_id = s.workspace_id
    WHERE NOT w.is_internal
),
ws_start AS (
    -- #43: start at first_seen_at, not created_at.
    SELECT w.workspace_id, least(w.first_seen_at, min(p.valid_from)) AS start_at
    FROM marts.dim_workspace w
    LEFT JOIN paid p ON p.workspace_id = w.workspace_id
    WHERE NOT w.is_internal
    GROUP BY w.workspace_id, w.first_seen_at
),
ordered AS (
    SELECT p.*, lag(p.valid_to) OVER (PARTITION BY p.workspace_id ORDER BY p.valid_from) AS prev_to
    FROM paid p
),
free_periods AS (
    -- Free time before each paid period: from the workspace start or the previous end.
    SELECT o.workspace_id, coalesce(o.prev_to, s.start_at) AS valid_from, o.valid_from AS valid_to
    FROM ordered o
    JOIN ws_start s ON s.workspace_id = o.workspace_id
    WHERE coalesce(o.prev_to, s.start_at) < o.valid_from
    UNION ALL
    -- Free time after the last paid period ends (cancelled, decision 20).
    SELECT workspace_id, max(valid_to), timestamptz 'infinity'
    FROM paid
    GROUP BY workspace_id
    HAVING max(valid_to) < timestamptz 'infinity'
    UNION ALL
    -- Customers that never subscribed: free from the start.
    SELECT s.workspace_id, s.start_at, timestamptz 'infinity'
    FROM ws_start s
    WHERE NOT EXISTS (SELECT 1 FROM paid p WHERE p.workspace_id = s.workspace_id)
)
SELECT workspace_id, valid_from, valid_to, plan, subscription_id, billing_period, price_usd,
       mrr_usd, true AS is_paid, false AS is_internal, 'paid' AS period_type
FROM paid
UNION ALL
SELECT workspace_id, valid_from, valid_to, 'free', NULL, NULL, NULL::numeric,
       0::numeric, false, false, 'free'
FROM free_periods
UNION ALL
-- #3: internal workspaces: one period, not paid, no MRR.
SELECT workspace_id, first_seen_at, timestamptz 'infinity', plan_current, NULL, NULL, NULL::numeric,
       0::numeric, false, true, 'internal'
FROM marts.dim_workspace
WHERE is_internal;
