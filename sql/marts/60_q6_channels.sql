-- Q6 "Which channels bring us customers who actually pay, and what does each one cost us?"
-- Customers only: internal workspaces excluded (#3, decision 19).
-- Channel per workspace: first touch is the main attribution, last touch the comparison
-- (#28, decision 29). Channels come from staging (#24, #25, #27; decision 28).
-- became_paying = ever had a subscription; paying_now = subscription active at end of data.
-- Revenue:
--   subscription_revenue_collected_usd: paid invoices, Jun-Nov (#29: void excluded).
--   refunded_usd: refunded invoices. They have their own status, so they are not in "paid".
--   credit_revenue_usd: Sep-Nov only (usage data starts 2026-09-01), net of refunds.
-- Ad spend: ad platforms are named like the channels (google_ads, linkedin_ads, meta_ads);
-- #23: LinkedIn AED spend already converted to USD in staging. Other channels have no spend.

CREATE TABLE marts.q6_channel_summary AS
WITH ws AS (
    SELECT 'first_touch' AS attribution, workspace_id, first_channel AS channel, ever_paid, paying_now
    FROM marts.dim_workspace WHERE NOT is_internal
    UNION ALL
    SELECT 'last_touch', workspace_id, last_channel, ever_paid, paying_now
    FROM marts.dim_workspace WHERE NOT is_internal
),
invoices AS (
    SELECT
        workspace_id,
        sum(amount) FILTER (WHERE status = 'paid') AS paid_usd,
        sum(amount) FILTER (WHERE status = 'refunded') AS refunded_usd
    FROM staging.stg_invoices
    GROUP BY workspace_id
),
credits AS (
    SELECT workspace_id, sum(credit_revenue_usd) AS credit_revenue_usd
    FROM marts.fct_runs
    GROUP BY workspace_id
),
by_channel AS (
    SELECT
        w.attribution,
        w.channel,
        count(*) AS signups,
        count(*) FILTER (WHERE w.ever_paid) AS became_paying,
        count(*) FILTER (WHERE w.paying_now) AS paying_now,
        coalesce(sum(i.paid_usd), 0) AS subscription_revenue_collected_usd,
        coalesce(sum(i.refunded_usd), 0) AS refunded_usd,
        coalesce(sum(c.credit_revenue_usd), 0) AS credit_revenue_usd
    FROM ws w
    LEFT JOIN invoices i ON i.workspace_id = w.workspace_id
    LEFT JOIN credits c ON c.workspace_id = w.workspace_id
    GROUP BY w.attribution, w.channel
),
spend AS (
    SELECT platform AS channel, sum(spend_usd) AS ad_spend_usd
    FROM staging.stg_ad_spend
    GROUP BY platform
)
SELECT
    b.attribution,
    b.channel,
    b.signups,
    b.became_paying,
    b.paying_now,
    round(100.0 * b.became_paying / b.signups, 1) AS paying_conversion_pct,
    b.subscription_revenue_collected_usd,
    b.refunded_usd,
    round(b.credit_revenue_usd, 2) AS credit_revenue_usd,
    round(b.subscription_revenue_collected_usd + b.credit_revenue_usd, 2) AS total_revenue_usd,
    round(coalesce(s.ad_spend_usd, 0), 2) AS ad_spend_usd,
    round(s.ad_spend_usd / nullif(b.signups, 0), 2) AS cost_per_signup_usd,
    round(s.ad_spend_usd / nullif(b.became_paying, 0), 2) AS cost_per_paying_customer_usd,
    round((b.subscription_revenue_collected_usd + b.credit_revenue_usd) / nullif(s.ad_spend_usd, 0), 2) AS revenue_per_ad_dollar
FROM by_channel b
LEFT JOIN spend s ON s.channel = b.channel;
