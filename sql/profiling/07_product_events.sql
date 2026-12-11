-- Profiling: raw.product_events (read-only).
-- 'at' carries a UTC offset; ::timestamptz converts it to the true instant.
SET TIME ZONE 'UTC';

-- [evt_dup_id] Is event_id unique?
SELECT count(*) - count(DISTINCT event_id) AS duplicate_ids
FROM raw.product_events;

-- [evt_blanks] Empty strings per column.
SELECT
    count(*) FILTER (WHERE workspace_id = '') AS workspace_id,
    count(*) FILTER (WHERE user_id = '')      AS user_id,
    count(*) FILTER (WHERE event = '')        AS event,
    count(*) FILTER (WHERE at = '')           AS at
FROM raw.product_events;

-- [evt_event_values] Event names.
SELECT event, count(*) AS n FROM raw.product_events GROUP BY 1 ORDER BY 2 DESC;

-- [evt_tz_offsets] Offsets used in 'at' (all local times, none in UTC/Z).
SELECT substring(at FROM '([+-]\d{2}:\d{2}|Z)$') AS utc_offset, count(*) AS n,
       (array_agg(event_id ORDER BY event_id))[1:3] AS examples
FROM raw.product_events
GROUP BY 1
ORDER BY n DESC;

-- [evt_offsets_per_user] Users whose events use more than one offset (offset is not a
-- fixed property of the user, so local clock time can't be compared across events).
SELECT count(*) AS users_with_many_offsets
FROM (SELECT user_id FROM raw.product_events
      GROUP BY 1 HAVING count(DISTINCT substring(at FROM '([+-]\d{2}:\d{2})$')) > 1) u;

-- [evt_local_vs_utc_day] Events whose calendar date in local time differs from the UTC date
-- (they would land on the wrong day if the offset were ignored).
SELECT count(*) AS n, (array_agg(event_id ORDER BY event_id))[1:3] AS examples
FROM raw.product_events
WHERE left(at, 10)::date <> (at::timestamptz AT TIME ZONE 'UTC')::date;

-- [evt_range] Range of the true (UTC) instants.
SELECT min(at::timestamptz) AS first_event, max(at::timestamptz) AS last_event,
       count(*) FILTER (WHERE at::timestamptz < '2026-05-01' OR at::timestamptz >= '2026-12-01') AS outside_expected
FROM raw.product_events;

-- [evt_dup_content] Same workspace + user + event + instant under different event_ids.
SELECT count(*) AS duplicate_groups, coalesce(sum(n - 1), 0) AS extra_rows,
       count(*) FILTER (WHERE n_raw_at > 1) AS groups_with_different_offsets,
       (array_agg(ids ORDER BY ids))[1:3] AS examples
FROM (
    SELECT workspace_id, user_id, event, at::timestamptz AS t, count(*) AS n,
           count(DISTINCT at) AS n_raw_at, array_agg(event_id ORDER BY event_id)::text AS ids
    FROM raw.product_events
    GROUP BY 1, 2, 3, 4
    HAVING count(*) > 1
) d;

-- [evt_links] workspace / user not found, or user belongs to another workspace.
SELECT count(*) FILTER (WHERE w.workspace_id IS NULL) AS unknown_workspace,
       count(*) FILTER (WHERE u.user_id IS NULL) AS unknown_user,
       count(*) FILTER (WHERE u.workspace_id <> e.workspace_id) AS user_in_other_workspace
FROM raw.product_events e
LEFT JOIN raw.workspaces w ON w.workspace_id = e.workspace_id
LEFT JOIN raw.users u ON u.user_id = e.user_id;

-- [evt_before_user_created] Events before the user (or workspace) existed.
SELECT count(*) FILTER (WHERE e.at::timestamptz < u.created_at::timestamptz) AS before_user_created,
       count(*) FILTER (WHERE e.at::timestamptz < w.created_at::timestamptz) AS before_workspace_created,
       (array_agg(e.event_id ORDER BY e.event_id) FILTER (WHERE e.at::timestamptz < u.created_at::timestamptz))[1:3] AS examples
FROM raw.product_events e
JOIN raw.users u ON u.user_id = e.user_id
JOIN raw.workspaces w ON w.workspace_id = e.workspace_id;

-- [evt_enrich_vs_runs] 'enrich_run' events vs enrich_runs rows: same user, same instant?
SELECT count(*) AS enrich_events,
       count(*) FILTER (WHERE EXISTS (SELECT 1 FROM raw.enrich_runs r
                                      WHERE r.user_id = e.user_id
                                        AND r.created_at::timestamptz = e.at::timestamptz)) AS match_run_exact,
       count(*) FILTER (WHERE EXISTS (SELECT 1 FROM raw.enrich_runs r
                                      WHERE r.user_id = e.user_id
                                        AND abs(extract(epoch FROM r.created_at::timestamptz - e.at::timestamptz)) < 1)) AS match_run_within_1s,
       (SELECT count(*) FROM raw.enrich_runs) AS runs
FROM raw.product_events e
WHERE e.event = 'enrich_run';

-- [evt_run_mismatch_totals] enrich_run events with no run, and runs with no event (match = same
-- user, within 1 second; events are stored without milliseconds).
SELECT
    (SELECT count(*) FROM raw.product_events e
      WHERE e.event = 'enrich_run'
        AND NOT EXISTS (SELECT 1 FROM raw.enrich_runs r WHERE r.user_id = e.user_id
                          AND abs(extract(epoch FROM r.created_at::timestamptz - e.at::timestamptz)) < 1)) AS events_without_run,
    (SELECT count(*) FROM raw.enrich_runs r
      WHERE NOT EXISTS (SELECT 1 FROM raw.product_events e WHERE e.event = 'enrich_run' AND e.user_id = r.user_id
                          AND abs(extract(epoch FROM r.created_at::timestamptz - e.at::timestamptz)) < 1)) AS runs_without_event,
    (SELECT (array_agg(e.event_id ORDER BY e.event_id))[1:3] FROM raw.product_events e
      WHERE e.event = 'enrich_run'
        AND NOT EXISTS (SELECT 1 FROM raw.enrich_runs r WHERE r.user_id = e.user_id
                          AND abs(extract(epoch FROM r.created_at::timestamptz - e.at::timestamptz)) < 1)) AS examples;

-- [evt_runs_without_event] enrich_runs with no matching 'enrich_run' event, by run source.
SELECT r.source, count(*) AS runs,
       count(*) FILTER (WHERE NOT EXISTS (
           SELECT 1 FROM raw.product_events e
           WHERE e.event = 'enrich_run' AND e.user_id = r.user_id
             AND abs(extract(epoch FROM r.created_at::timestamptz - e.at::timestamptz)) < 1)) AS without_event
FROM raw.enrich_runs r
GROUP BY r.source
ORDER BY r.source;
