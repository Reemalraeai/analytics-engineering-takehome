-- staging.stg_ad_spend: one row per day, platform and campaign.
-- Fixes: #23 (LinkedIn spend in AED from June to September).

CREATE TABLE staging.stg_ad_spend AS
SELECT
    date::date AS date,
    platform,
    campaign,
    clicks::int AS clicks,
    CASE
        WHEN currency = 'USD' THEN spend::numeric
        -- #23: AED is pegged to the dollar at 3.6725 AED per USD. Not rounded, so
        -- sums over many days don't collect rounding error.
        WHEN currency = 'AED' THEN spend::numeric / 3.6725
        -- Any other currency stays NULL, which test_required_not_null reports.
    END AS spend_usd,
    spend::numeric AS spend_original,
    currency AS currency_original,
    _source_file,
    _line_no
FROM raw.ad_spend;
