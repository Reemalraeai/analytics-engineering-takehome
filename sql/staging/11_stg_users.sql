-- staging.stg_users: one row per user.
-- Fixes: #6 (activity before users.created_at).

CREATE TABLE staging.stg_users AS
SELECT
    u.user_id,
    u.workspace_id,
    u.email,
    -- #6: kept as delivered (decision 21).
    u.created_at::timestamptz AS created_at,
    -- #6: earliest sign of the user, used for user activity metrics.
    -- least() ignores NULLs, so users with no runs or events keep created_at.
    least(u.created_at::timestamptz, r.first_run_at, e.first_event_at) AS first_seen_at,
    u._source_file,
    u._line_no
FROM raw.users u
LEFT JOIN (
    SELECT user_id, min(created_at) AS first_run_at
    FROM staging.stg_enrich_runs
    GROUP BY user_id
) r ON r.user_id = u.user_id
LEFT JOIN (
    SELECT user_id, min(at) AS first_event_at
    FROM staging.stg_product_events
    GROUP BY user_id
) e ON e.user_id = u.user_id;
