-- Profiling: raw.workspace_plan_history (read-only).
-- Timestamps without an offset are read as UTC (DATA.md).
SET TIME ZONE 'UTC';

-- [wph_full_dup] Fully duplicated rows.
SELECT count(*) AS duplicated_groups, coalesce(sum(n - 1), 0) AS extra_rows
FROM (
    SELECT workspace_id, plan, effective_from, count(*) AS n
    FROM raw.workspace_plan_history
    GROUP BY 1, 2, 3
    HAVING count(*) > 1
) d;

-- [wph_blanks] Empty strings per column.
SELECT
    count(*) FILTER (WHERE workspace_id = '')   AS workspace_id,
    count(*) FILTER (WHERE plan = '')           AS plan,
    count(*) FILTER (WHERE effective_from = '') AS effective_from
FROM raw.workspace_plan_history;

-- [wph_ts_format] Two timestamp shapes: ISO with Z, and 'YYYY-MM-DD HH:MM:SS' with no zone.
SELECT regexp_replace(effective_from, '[0-9]', '9', 'g') AS shape,
       count(*) AS n,
       (array_agg(workspace_id || ' ' || effective_from ORDER BY _line_no))[1:3] AS examples
FROM raw.workspace_plan_history
GROUP BY 1;

-- [wph_plan_not_in_plans] Plans that don't exist in raw.plans.
SELECT h.plan, count(*) AS n
FROM raw.workspace_plan_history h
LEFT JOIN raw.plans p ON p.plan = h.plan
WHERE p.plan IS NULL
GROUP BY h.plan;

-- [wph_orphan_ws] workspace_id not in workspaces.
SELECT count(*) AS n
FROM raw.workspace_plan_history h
WHERE NOT EXISTS (SELECT 1 FROM raw.workspaces w WHERE w.workspace_id = h.workspace_id);

-- [wph_ws_missing] Workspaces with no plan history at all.
SELECT count(*) AS n
FROM raw.workspaces w
WHERE NOT EXISTS (SELECT 1 FROM raw.workspace_plan_history h WHERE h.workspace_id = w.workspace_id);

-- [wph_same_plan_twice] Consecutive history rows with the same plan (no real change).
SELECT count(*) AS n, (array_agg(workspace_id ORDER BY workspace_id))[1:3] AS examples
FROM (
    SELECT workspace_id, plan,
           lag(plan) OVER (PARTITION BY workspace_id ORDER BY effective_from::timestamptz) AS prev_plan
    FROM raw.workspace_plan_history
) x
WHERE plan = prev_plan;

-- [wph_first_vs_created] First history row vs workspace created_at. The zone-less format has
-- no milliseconds, so also compare at whole-second precision.
SELECT count(*) FILTER (WHERE first_from < w.created_at::timestamptz) AS starts_before_created,
       count(*) FILTER (WHERE first_from = w.created_at::timestamptz) AS starts_at_created,
       count(*) FILTER (WHERE first_from > w.created_at::timestamptz) AS starts_after_created,
       count(*) FILTER (WHERE first_from = date_trunc('second', w.created_at::timestamptz)
                          AND first_from <> w.created_at::timestamptz) AS equal_after_dropping_ms
FROM (
    SELECT workspace_id, min(effective_from::timestamptz) AS first_from
    FROM raw.workspace_plan_history
    GROUP BY workspace_id
) h
JOIN raw.workspaces w USING (workspace_id);

-- [wph_latest_vs_current] Latest history plan differs from workspaces.plan.
SELECT count(*) AS n,
       (array_agg(workspace_id || ': history=' || latest_plan || ' current=' || current_plan ORDER BY workspace_id))[1:3] AS examples
FROM (
    SELECT DISTINCT ON (h.workspace_id)
           h.workspace_id, h.plan AS latest_plan, w.plan AS current_plan
    FROM raw.workspace_plan_history h
    JOIN raw.workspaces w USING (workspace_id)
    ORDER BY h.workspace_id, h.effective_from::timestamptz DESC
) x
WHERE latest_plan <> current_plan;

-- [wph_vs_subscriptions] Each paid plan period in history should match a subscription
-- for the same workspace and plan starting at the same moment.
SELECT count(*) AS paid_history_rows,
       count(*) FILTER (WHERE s.subscription_id IS NULL) AS no_matching_subscription,
       count(*) FILTER (WHERE s.subscription_id IS NULL AND exists_same_plan) AS plan_matches_but_time_differs,
       (array_agg(h.workspace_id || ' ' || h.plan || ' ' || h.effective_from ORDER BY h.workspace_id)
            FILTER (WHERE s.subscription_id IS NULL))[1:3] AS examples
FROM (
    SELECT h.*,
           EXISTS (SELECT 1 FROM raw.subscriptions s2
                   WHERE s2.workspace_id = h.workspace_id AND s2.plan = h.plan) AS exists_same_plan
    FROM raw.workspace_plan_history h
    WHERE h.plan <> 'free'
) h
LEFT JOIN raw.subscriptions s
       ON s.workspace_id = h.workspace_id
      AND s.plan = h.plan
      AND date_trunc('second', s.started_at::timestamptz) = date_trunc('second', h.effective_from::timestamptz);

-- [wph_subs_without_history] Subscriptions with no history row for that workspace + plan.
SELECT count(*) AS n, (array_agg(subscription_id ORDER BY subscription_id))[1:3] AS examples
FROM raw.subscriptions s
WHERE NOT EXISTS (
    SELECT 1 FROM raw.workspace_plan_history h
    WHERE h.workspace_id = s.workspace_id AND h.plan = s.plan
);
