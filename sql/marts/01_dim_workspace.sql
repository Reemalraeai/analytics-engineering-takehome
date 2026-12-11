-- marts.dim_workspace: one row per workspace, with the facts every question slices by.
-- #3: is_internal comes from staging (decision 19); customer metrics filter on it.
-- #4: the paid status is derived from subscriptions, not from workspaces.plan, which still
--     shows the paid plan after a cancellation (decision 20).
-- #43: 2 workspaces have a run (and product events) hours before workspaces.created_at.
--     created_at is kept (signups); first_seen_at = least(created_at, first run, first event)
--     is where the workspace's plan periods start (same approach as #6, decision 21).
-- End of data = 2026-12-01 00:00 UTC.

CREATE TABLE marts.dim_workspace AS
WITH activity AS (
    SELECT workspace_id, min(created_at) AS first_activity_at
    FROM staging.stg_enrich_runs
    GROUP BY workspace_id
    UNION ALL
    SELECT workspace_id, min(at)
    FROM staging.stg_product_events
    GROUP BY workspace_id
),
first_activity AS (
    SELECT workspace_id, min(first_activity_at) AS first_activity_at
    FROM activity
    GROUP BY workspace_id
),
subs AS (
    SELECT
        workspace_id,
        min(started_at) AS first_paid_at,
        -- Active at the end of data: started before it and not ended by then.
        bool_or(started_at <= timestamptz '2026-12-01 00:00:00+00'
                AND (ended_at IS NULL OR ended_at > timestamptz '2026-12-01 00:00:00+00')) AS paying_now,
        max(ended_at) FILTER (WHERE end_reason = 'cancelled') AS cancelled_at
    FROM staging.stg_subscriptions
    GROUP BY workspace_id
),
active_plan AS (
    -- The plan of the subscription active at the end of data (subscriptions never overlap).
    SELECT DISTINCT ON (workspace_id) workspace_id, plan
    FROM staging.stg_subscriptions
    WHERE ended_at IS NULL OR ended_at > timestamptz '2026-12-01 00:00:00+00'
    ORDER BY workspace_id, started_at DESC
)
SELECT
    w.workspace_id,
    w.name,
    w.created_at,
    -- #43: least() ignores NULL, so a workspace with no activity keeps created_at.
    least(w.created_at, fa.first_activity_at) AS first_seen_at,
    date_trunc('month', w.created_at)::date AS signup_month,
    w.is_internal,
    w.byok,
    a.first_channel,
    a.last_channel,
    a.first_utm_campaign,
    a.last_utm_campaign,
    w.plan_current,
    (s.workspace_id IS NOT NULL) AS ever_paid,
    s.first_paid_at,
    coalesce(s.paying_now, false) AS paying_now,
    s.cancelled_at,
    -- #3: internal workspaces keep the plan they show; they have no subscription.
    CASE WHEN w.is_internal THEN w.plan_current ELSE coalesce(ap.plan, 'free') END AS current_plan_derived,
    -- #4: a customer that cancelled, has no active subscription, and still shows a paid plan.
    (NOT w.is_internal
     AND s.cancelled_at IS NOT NULL
     AND NOT coalesce(s.paying_now, false)
     AND w.plan_current <> 'free') AS plan_shows_paid_after_cancel
FROM staging.stg_workspaces w
LEFT JOIN first_activity fa ON fa.workspace_id = w.workspace_id
LEFT JOIN staging.stg_signup_attribution a ON a.workspace_id = w.workspace_id
LEFT JOIN subs s ON s.workspace_id = w.workspace_id
LEFT JOIN active_plan ap ON ap.workspace_id = w.workspace_id;
