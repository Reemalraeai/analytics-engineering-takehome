-- Profiling: raw.signup_attribution (read-only).
SET TIME ZONE 'UTC';

-- [sa_dup_id] One row per workspace?
SELECT count(*) - count(DISTINCT workspace_id) AS duplicate_ids FROM raw.signup_attribution;

-- [sa_blanks] Empty strings per column.
SELECT
    count(*) FILTER (WHERE signup_at = '')          AS signup_at,
    count(*) FILTER (WHERE first_utm_source = '')   AS first_utm_source,
    count(*) FILTER (WHERE first_utm_medium = '')   AS first_utm_medium,
    count(*) FILTER (WHERE first_utm_campaign = '') AS first_utm_campaign,
    count(*) FILTER (WHERE first_referrer = '')     AS first_referrer,
    count(*) FILTER (WHERE last_utm_source = '')    AS last_utm_source,
    count(*) FILTER (WHERE last_utm_medium = '')    AS last_utm_medium,
    count(*) FILTER (WHERE last_utm_campaign = '')  AS last_utm_campaign,
    count(*) FILTER (WHERE landing_page = '')       AS landing_page
FROM raw.signup_attribution;

-- [sa_utm_source_values] utm_source spellings (first and last touch together).
SELECT v AS utm_source, count(*) AS n
FROM raw.signup_attribution, LATERAL (VALUES (first_utm_source), (last_utm_source)) t(v)
GROUP BY 1
ORDER BY lower(v), n DESC;

-- [sa_utm_source_variants] Rows whose source is not one consistent lowercase name per platform
-- (anything other than google / linkedin / meta / newsletter, or blank).
SELECT count(*) AS rows_affected,
       (array_agg(workspace_id ORDER BY workspace_id))[1:3] AS examples
FROM raw.signup_attribution
WHERE first_utm_source NOT IN ('', 'google', 'linkedin', 'meta', 'newsletter')
   OR last_utm_source  NOT IN ('', 'google', 'linkedin', 'meta', 'newsletter');

-- [sa_utm_medium_values] utm_medium spellings.
SELECT v AS utm_medium, count(*) AS n
FROM raw.signup_attribution, LATERAL (VALUES (first_utm_medium), (last_utm_medium)) t(v)
GROUP BY 1
ORDER BY lower(v), n DESC;

-- [sa_utm_medium_variants] Rows using a medium other than cpc / paid_social / email (or blank).
SELECT count(*) AS rows_affected, (array_agg(workspace_id ORDER BY workspace_id))[1:3] AS examples
FROM raw.signup_attribution
WHERE first_utm_medium NOT IN ('', 'cpc', 'paid_social', 'email')
   OR last_utm_medium  NOT IN ('', 'cpc', 'paid_social', 'email');

-- [sa_source_medium_pairs] Source x medium combinations (to map each to a channel).
SELECT first_utm_source, first_utm_medium, count(*) AS n
FROM raw.signup_attribution
GROUP BY 1, 2
ORDER BY 1, 2;

-- [sa_utm_campaign_variants] Campaigns written with upper case or '-' instead of '_'.
SELECT count(*) AS rows_affected, (array_agg(workspace_id ORDER BY workspace_id))[1:3] AS examples
FROM raw.signup_attribution
WHERE first_utm_campaign <> replace(lower(first_utm_campaign), '-', '_')
   OR last_utm_campaign  <> replace(lower(last_utm_campaign), '-', '_');

-- [sa_partial_utm] utm source / medium / campaign not all blank or all set together.
SELECT count(*) FILTER (WHERE (first_utm_source = '') <> (first_utm_medium = '')
                           OR (first_utm_source = '') <> (first_utm_campaign = '')) AS first_partial,
       count(*) FILTER (WHERE (last_utm_source = '') <> (last_utm_medium = '')
                           OR (last_utm_source = '') <> (last_utm_campaign = '')) AS last_partial
FROM raw.signup_attribution;

-- [sa_no_utm] Blank first-touch UTM: what referrer / last touch do they have?
SELECT first_referrer, (last_utm_source <> '') AS has_last_utm, count(*) AS n,
       (array_agg(workspace_id ORDER BY workspace_id))[1:3] AS examples
FROM raw.signup_attribution
WHERE first_utm_source = ''
GROUP BY 1, 2
ORDER BY 1, 2;

-- [sa_referrer_with_utm] Referrer set together with a UTM source (which one wins?).
SELECT first_referrer, first_utm_source, count(*) AS n
FROM raw.signup_attribution
WHERE first_referrer <> ''
GROUP BY 1, 2
ORDER BY 1, 2;

-- [sa_first_vs_last] First touch differs from last touch.
SELECT count(*) AS n, (array_agg(workspace_id ORDER BY workspace_id))[1:3] AS examples
FROM raw.signup_attribution
WHERE (first_utm_source, first_utm_medium, first_utm_campaign) IS DISTINCT FROM
      (last_utm_source, last_utm_medium, last_utm_campaign);

-- [sa_signup_vs_created] signup_at vs workspaces.created_at.
SELECT count(*) AS n,
       count(*) FILTER (WHERE s.signup_at::timestamptz = w.created_at::timestamptz) AS equal,
       count(*) FILTER (WHERE s.signup_at::timestamptz <> w.created_at::timestamptz) AS differ,
       count(*) FILTER (WHERE w.workspace_id IS NULL) AS no_workspace
FROM raw.signup_attribution s
LEFT JOIN raw.workspaces w USING (workspace_id);

-- [sa_ws_coverage] Workspaces with no attribution row.
SELECT count(*) AS n
FROM raw.workspaces w
WHERE NOT EXISTS (SELECT 1 FROM raw.signup_attribution s WHERE s.workspace_id = w.workspace_id);

-- [sa_internal] Attribution rows for internal/test workspaces.
SELECT s.*
FROM raw.signup_attribution s
WHERE workspace_id IN ('ws_015', 'ws_022', 'ws_030');

-- [sa_range] Signups by month (DATA.md: signups go back to May).
SELECT left(signup_at, 7) AS month, count(*) AS n
FROM raw.signup_attribution
GROUP BY 1
ORDER BY 1;
