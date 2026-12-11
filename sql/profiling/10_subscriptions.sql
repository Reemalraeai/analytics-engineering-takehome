-- Profiling: raw.subscriptions (read-only).
SET TIME ZONE 'UTC';

-- [sub_dup_id] Is subscription_id unique?
SELECT count(*) - count(DISTINCT subscription_id) AS duplicate_ids FROM raw.subscriptions;

-- [sub_blanks] Empty strings per column (ended_at / end_reason blank = still active).
SELECT
    count(*) FILTER (WHERE workspace_id = '')   AS workspace_id,
    count(*) FILTER (WHERE plan = '')           AS plan,
    count(*) FILTER (WHERE billing_period = '') AS billing_period,
    count(*) FILTER (WHERE price_usd = '')      AS price_usd,
    count(*) FILTER (WHERE started_at = '')     AS started_at,
    count(*) FILTER (WHERE ended_at = '')       AS ended_at,
    count(*) FILTER (WHERE end_reason = '')     AS end_reason,
    count(*) FILTER (WHERE (ended_at = '') <> (end_reason = '')) AS ended_at_without_reason_or_vice_versa
FROM raw.subscriptions;

-- [sub_price_vs_plan] Price per plan and billing period (expected: annual = 10 x monthly).
SELECT plan, billing_period, price_usd, count(*) AS n
FROM raw.subscriptions
GROUP BY 1, 2, 3
ORDER BY 1, 2;

-- [sub_price_inconsistent] Same plan + period with more than one price.
SELECT plan, billing_period, count(DISTINCT price_usd) AS prices
FROM raw.subscriptions
GROUP BY 1, 2
HAVING count(DISTINCT price_usd) > 1;

-- [sub_plan_unknown] Plans not in raw.plans, or subscriptions on the free plan.
SELECT count(*) FILTER (WHERE p.plan IS NULL) AS unknown_plan,
       count(*) FILTER (WHERE s.plan = 'free') AS free_plan_subscription
FROM raw.subscriptions s
LEFT JOIN raw.plans p ON p.plan = s.plan;

-- [sub_end_before_start] ended_at before started_at.
SELECT count(*) AS n
FROM raw.subscriptions
WHERE ended_at <> '' AND ended_at::timestamptz < started_at::timestamptz;

-- [sub_range] Start / end ranges and anything after the data ends.
SELECT min(started_at::timestamptz) AS first_start, max(started_at::timestamptz) AS last_start,
       max(nullif(ended_at, '')::timestamptz) AS last_end,
       count(*) FILTER (WHERE ended_at <> '' AND ended_at::timestamptz >= '2026-12-01') AS ends_after_data
FROM raw.subscriptions;

-- [sub_overlap] Two subscriptions of one workspace active at the same time.
SELECT count(*) AS overlapping_pairs, (array_agg(a.subscription_id || '/' || b.subscription_id))[1:3] AS examples
FROM raw.subscriptions a
JOIN raw.subscriptions b
  ON a.workspace_id = b.workspace_id AND a.subscription_id < b.subscription_id
 AND a.started_at::timestamptz < coalesce(nullif(b.ended_at, '')::timestamptz, 'infinity')
 AND b.started_at::timestamptz < coalesce(nullif(a.ended_at, '')::timestamptz, 'infinity');

-- [sub_upgrade_chain] 'upgraded' subscriptions: does a new subscription start exactly at ended_at?
SELECT count(*) AS upgraded,
       count(*) FILTER (WHERE EXISTS (SELECT 1 FROM raw.subscriptions n
                                      WHERE n.workspace_id = s.workspace_id
                                        AND n.started_at = s.ended_at)) AS followed_by_new_sub,
       count(*) FILTER (WHERE EXISTS (SELECT 1 FROM raw.subscriptions n
                                      JOIN raw.plans pn ON pn.plan = n.plan
                                      JOIN raw.plans po ON po.plan = s.plan
                                      WHERE n.workspace_id = s.workspace_id AND n.started_at = s.ended_at
                                        AND pn.usd_per_credit::numeric >= po.usd_per_credit::numeric)) AS new_plan_not_higher
FROM raw.subscriptions s
WHERE s.end_reason = 'upgraded';

-- [sub_links] workspace not found.
SELECT count(*) AS n
FROM raw.subscriptions s
WHERE NOT EXISTS (SELECT 1 FROM raw.workspaces w WHERE w.workspace_id = s.workspace_id);

-- [sub_cancelled_but_plan_paid] Cancelled (and not replaced) subscriptions whose workspace
-- still shows a paid plan in workspaces.plan and in the latest plan history row.
SELECT count(*) AS n,
       count(*) FILTER (WHERE w.plan <> 'free') AS workspace_plan_still_paid,
       count(*) FILTER (WHERE h.plan <> 'free') AS latest_history_still_paid,
       (array_agg(s.subscription_id || ' ' || s.workspace_id || ' plan=' || w.plan ORDER BY s.subscription_id))[1:3] AS examples
FROM raw.subscriptions s
JOIN raw.workspaces w USING (workspace_id)
JOIN LATERAL (
    SELECT plan FROM raw.workspace_plan_history h
    WHERE h.workspace_id = s.workspace_id
    ORDER BY h.effective_from::timestamptz DESC LIMIT 1
) h ON true
WHERE s.end_reason = 'cancelled'
  AND NOT EXISTS (SELECT 1 FROM raw.subscriptions n
                  WHERE n.workspace_id = s.workspace_id
                    AND n.started_at::timestamptz >= s.ended_at::timestamptz);

-- [sub_vs_history] Each subscription start should have a plan-history row with the same
-- plan at the same second (history zone-less rows have no milliseconds).
SELECT count(*) AS subscriptions,
       count(*) FILTER (WHERE NOT EXISTS (
           SELECT 1 FROM raw.workspace_plan_history h
           WHERE h.workspace_id = s.workspace_id AND h.plan = s.plan
             AND date_trunc('second', h.effective_from::timestamptz) = date_trunc('second', s.started_at::timestamptz))) AS no_matching_history_row
FROM raw.subscriptions s;

-- [sub_paid_ws_without_sub] Workspaces whose current plan is paid but have no subscription.
SELECT count(*) AS n, (array_agg(w.workspace_id || ' ' || w.name ORDER BY w.workspace_id))[1:3] AS examples
FROM raw.workspaces w
WHERE w.plan <> 'free'
  AND NOT EXISTS (SELECT 1 FROM raw.subscriptions s WHERE s.workspace_id = w.workspace_id);

-- [sub_start_vs_created] Subscription start vs workspace creation.
SELECT count(*) FILTER (WHERE s.started_at::timestamptz < date_trunc('second', w.created_at::timestamptz)) AS starts_before_workspace,
       count(*) FILTER (WHERE date_trunc('second', s.started_at::timestamptz) = date_trunc('second', w.created_at::timestamptz)) AS starts_at_creation,
       count(*) FILTER (WHERE s.started_at::timestamptz > w.created_at::timestamptz) AS starts_later
FROM raw.subscriptions s
JOIN raw.workspaces w USING (workspace_id);
