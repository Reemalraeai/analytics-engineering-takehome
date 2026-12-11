-- Profiling: raw.users (read-only).
SET TIME ZONE 'UTC';

-- [usr_dup_id] Is user_id unique?
SELECT count(*) - count(DISTINCT user_id) AS duplicate_ids
FROM raw.users;

-- [usr_blanks] Empty strings per column.
SELECT
    count(*) FILTER (WHERE user_id = '')      AS user_id,
    count(*) FILTER (WHERE workspace_id = '') AS workspace_id,
    count(*) FILTER (WHERE email = '')        AS email,
    count(*) FILTER (WHERE created_at = '')   AS created_at
FROM raw.users;

-- [usr_dup_email] Emails shared by more than one user, ignoring case and spaces.
SELECT count(*) AS emails_shared, coalesce(sum(n), 0) AS users_involved,
       (array_agg(users ORDER BY email))[1:3] AS examples
FROM (
    SELECT lower(btrim(email)) AS email, count(*) AS n, array_agg(user_id ORDER BY user_id)::text AS users
    FROM raw.users
    GROUP BY 1
    HAVING count(*) > 1
) d;

-- [usr_email_case] Emails with uppercase letters or surrounding spaces.
SELECT count(*) FILTER (WHERE email <> lower(email)) AS has_uppercase,
       count(*) FILTER (WHERE email <> btrim(email)) AS has_spaces,
       count(*) FILTER (WHERE email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$') AS not_email_shaped
FROM raw.users;

-- [usr_orphan_ws] workspace_id not in workspaces.
SELECT count(*) AS n, (array_agg(user_id ORDER BY user_id))[1:3] AS examples
FROM raw.users u
WHERE NOT EXISTS (SELECT 1 FROM raw.workspaces w WHERE w.workspace_id = u.workspace_id);

-- [usr_before_ws] User created before their workspace existed.
SELECT count(*) AS n, (array_agg(u.user_id ORDER BY u.user_id))[1:3] AS examples,
       max(w.created_at::timestamptz - u.created_at::timestamptz) AS max_gap
FROM raw.users u
JOIN raw.workspaces w USING (workspace_id)
WHERE u.created_at::timestamptz < w.created_at::timestamptz;

-- [usr_activity_before_created] Runs and product events by a user before users.created_at.
SELECT 'enrich_runs' AS source, count(*) AS rows_before, count(DISTINCT r.user_id) AS users,
       max(u.created_at::timestamptz - r.created_at::timestamptz) AS max_gap,
       (array_agg(r.run_id ORDER BY r.run_id))[1:3] AS examples
FROM raw.enrich_runs r JOIN raw.users u USING (user_id)
WHERE r.created_at::timestamptz < u.created_at::timestamptz
UNION ALL
SELECT 'product_events', count(*), count(DISTINCT e.user_id),
       max(u.created_at::timestamptz - e.at::timestamptz),
       (array_agg(e.event_id ORDER BY e.event_id))[1:3]
FROM raw.product_events e JOIN raw.users u USING (user_id)
WHERE e.at::timestamptz < u.created_at::timestamptz;

-- [usr_activity_before_created_users] Distinct users with any run or event before created_at.
SELECT count(DISTINCT user_id) AS users
FROM (
    SELECT r.user_id FROM raw.enrich_runs r JOIN raw.users u USING (user_id)
    WHERE r.created_at::timestamptz < u.created_at::timestamptz
    UNION
    SELECT e.user_id FROM raw.product_events e JOIN raw.users u USING (user_id)
    WHERE e.at::timestamptz < u.created_at::timestamptz
) x;

-- [usr_created_range] created_at range and shape.
SELECT regexp_replace(created_at, '[0-9]', '9', 'g') AS shape, count(*) AS n,
       min(created_at::timestamptz), max(created_at::timestamptz)
FROM raw.users
GROUP BY 1;
