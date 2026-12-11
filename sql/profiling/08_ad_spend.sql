-- Profiling: raw.ad_spend (read-only).
SET TIME ZONE 'UTC';

-- [ad_blanks] Empty strings per column.
SELECT
    count(*) FILTER (WHERE date = '')     AS date,
    count(*) FILTER (WHERE platform = '') AS platform,
    count(*) FILTER (WHERE campaign = '') AS campaign,
    count(*) FILTER (WHERE currency = '') AS currency,
    count(*) FILTER (WHERE spend = '')    AS spend,
    count(*) FILTER (WHERE clicks = '')   AS clicks
FROM raw.ad_spend;

-- [ad_dup_key] Duplicate date + platform + campaign rows.
SELECT count(*) AS duplicate_keys, coalesce(sum(n - 1), 0) AS extra_rows
FROM (SELECT date, platform, campaign, count(*) AS n FROM raw.ad_spend GROUP BY 1, 2, 3 HAVING count(*) > 1) d;

-- [ad_full_dup] Fully identical rows.
SELECT count(*) AS n
FROM (SELECT date, platform, campaign, currency, spend, clicks FROM raw.ad_spend GROUP BY 1, 2, 3, 4, 5, 6 HAVING count(*) > 1) d;

-- [ad_platform_campaign] Platform x campaign combinations and row counts.
SELECT platform, campaign, count(*) AS days, min(date) AS first_day, max(date) AS last_day
FROM raw.ad_spend
GROUP BY 1, 2
ORDER BY 1, 2;

-- [ad_currency] Currencies by platform and month.
SELECT platform, currency, left(date, 7) AS month, count(*) AS n
FROM raw.ad_spend
GROUP BY 1, 2, 3
HAVING currency <> 'USD'
ORDER BY 1, 3;

-- [ad_currency_rows] Rows not in USD.
SELECT count(*) AS n, (array_agg(date || ' ' || platform || ' ' || campaign ORDER BY date))[1:3] AS examples
FROM raw.ad_spend
WHERE currency <> 'USD';

-- [ad_aed_scale] Spend per click by currency for the same platform + campaign
-- (AED rows should be ~3.67x USD rows if they are really AED amounts).
SELECT platform, campaign, currency, count(*) AS n,
       round(sum(spend::numeric) / nullif(sum(clicks::int), 0), 3) AS spend_per_click
FROM raw.ad_spend
WHERE (platform, campaign) IN (SELECT platform, campaign FROM raw.ad_spend WHERE currency <> 'USD')
GROUP BY 1, 2, 3
ORDER BY 1, 2, 3;

-- [ad_date_range] Date range and missing days per platform + campaign.
SELECT platform, campaign,
       (max(date::date) - min(date::date) + 1) - count(DISTINCT date) AS missing_days
FROM raw.ad_spend
GROUP BY 1, 2;

-- [ad_ranges] Negative or zero spend / clicks; non-numeric values.
SELECT count(*) FILTER (WHERE spend !~ '^-?[0-9]+(\.[0-9]+)?$') AS spend_not_numeric,
       count(*) FILTER (WHERE clicks !~ '^[0-9]+$') AS clicks_not_integer,
       count(*) FILTER (WHERE spend::numeric < 0) AS negative_spend,
       count(*) FILTER (WHERE spend::numeric = 0) AS zero_spend,
       count(*) FILTER (WHERE clicks::int = 0) AS zero_clicks,
       min(spend::numeric) AS min_spend, max(spend::numeric) AS max_spend
FROM raw.ad_spend;

-- [ad_campaign_vs_utm] Campaigns in ad_spend vs campaign names seen in signup UTMs (lower-cased,
-- '-' -> '_'): which spend campaigns have no signups, and which UTM campaigns have no spend.
SELECT coalesce(a.campaign, u.campaign) AS campaign, (a.campaign IS NOT NULL) AS in_ad_spend, (u.campaign IS NOT NULL) AS in_utm
FROM (SELECT DISTINCT campaign FROM raw.ad_spend) a
FULL JOIN (
    SELECT DISTINCT replace(lower(c), '-', '_') AS campaign
    FROM raw.signup_attribution, LATERAL (VALUES (first_utm_campaign), (last_utm_campaign)) v(c)
    WHERE c <> ''
) u ON u.campaign = a.campaign
ORDER BY 1;
