-- Profiling: raw.invoices (read-only).
SET TIME ZONE 'UTC';

-- [inv_dup_id] Is invoice_id unique?
SELECT count(*) - count(DISTINCT invoice_id) AS duplicate_ids FROM raw.invoices;

-- [inv_blanks] Empty strings per column.
SELECT
    count(*) FILTER (WHERE workspace_id = '')    AS workspace_id,
    count(*) FILTER (WHERE subscription_id = '') AS subscription_id,
    count(*) FILTER (WHERE issued_at = '')       AS issued_at,
    count(*) FILTER (WHERE period_start = '')    AS period_start,
    count(*) FILTER (WHERE period_end = '')      AS period_end,
    count(*) FILTER (WHERE amount = '')          AS amount,
    count(*) FILTER (WHERE currency = '')        AS currency,
    count(*) FILTER (WHERE status = '')          AS status
FROM raw.invoices;

-- [inv_status_currency] Status and currency values.
SELECT status, currency, count(*) AS n, (array_agg(invoice_id ORDER BY invoice_id))[1:3] AS examples
FROM raw.invoices
GROUP BY 1, 2
ORDER BY n DESC;

-- [inv_links] Subscription / workspace not found, or invoice workspace differs from the subscription's.
SELECT count(*) FILTER (WHERE s.subscription_id IS NULL) AS unknown_subscription,
       count(*) FILTER (WHERE s.workspace_id <> i.workspace_id) AS workspace_mismatch
FROM raw.invoices i
LEFT JOIN raw.subscriptions s USING (subscription_id);

-- [inv_amount_vs_price] Invoice amount differs from the subscription price.
SELECT count(*) AS n, (array_agg(i.invoice_id ORDER BY i.invoice_id))[1:3] AS examples
FROM raw.invoices i
JOIN raw.subscriptions s USING (subscription_id)
WHERE i.amount::numeric <> s.price_usd::numeric;

-- [inv_dup_period] More than one invoice for the same subscription + period_start.
SELECT count(*) AS duplicate_periods, coalesce(sum(n - 1), 0) AS extra_invoices,
       (array_agg(ids ORDER BY ids))[1:3] AS examples
FROM (
    SELECT subscription_id, period_start, count(*) AS n,
           string_agg(invoice_id || ':' || status, ',' ORDER BY invoice_id) AS ids
    FROM raw.invoices
    GROUP BY 1, 2
    HAVING count(*) > 1
) d;

-- [inv_void_detail] Void invoices: is there another invoice for the same period?
SELECT v.invoice_id, v.issued_at, o.invoice_id AS other_invoice, o.status AS other_status,
       v.issued_at::timestamptz - o.issued_at::timestamptz AS issued_after_other
FROM raw.invoices v
LEFT JOIN raw.invoices o
       ON o.subscription_id = v.subscription_id AND o.period_start = v.period_start AND o.invoice_id <> v.invoice_id
WHERE v.status = 'void'
ORDER BY v.invoice_id;

-- [inv_period_length] Period length by billing period (monthly ~ 1 month, annual ~ 1 year).
SELECT s.billing_period,
       (i.period_end::timestamptz - i.period_start::timestamptz) AS period_length,
       count(*) AS n
FROM raw.invoices i
JOIN raw.subscriptions s USING (subscription_id)
GROUP BY 1, 2
ORDER BY 1, 2;

-- [inv_billing_day_28] Periods ending on the 28th although the subscription started later in
-- the month (billing anchor capped at day 28).
SELECT count(*) AS n, (array_agg(i.invoice_id ORDER BY i.invoice_id))[1:3] AS examples
FROM raw.invoices i
JOIN raw.subscriptions s USING (subscription_id)
WHERE extract(day FROM s.started_at::timestamptz) > 28
  AND extract(day FROM i.period_end::timestamptz) = 28;

-- [inv_issued_vs_start] issued_at vs period_start (expected equal; void re-issues later).
SELECT status, count(*) FILTER (WHERE issued_at = period_start) AS issued_at_start,
       count(*) FILTER (WHERE issued_at <> period_start) AS issued_other
FROM raw.invoices
GROUP BY 1;

-- [inv_outside_sub] Invoice periods starting before the subscription started or after it ended.
SELECT count(*) FILTER (WHERE i.period_start::timestamptz < s.started_at::timestamptz) AS starts_before_sub,
       count(*) FILTER (WHERE s.ended_at <> '' AND i.period_start::timestamptz >= s.ended_at::timestamptz) AS starts_after_sub_end,
       (array_agg(i.invoice_id ORDER BY i.invoice_id) FILTER (
            WHERE s.ended_at <> '' AND i.period_start::timestamptz >= s.ended_at::timestamptz))[1:3] AS examples
FROM raw.invoices i
JOIN raw.subscriptions s USING (subscription_id);

-- [inv_period_beyond_end] Last invoice period runs past the subscription's end (no proration).
SELECT s.end_reason, count(*) AS n, (array_agg(i.invoice_id ORDER BY i.invoice_id))[1:3] AS examples
FROM raw.invoices i
JOIN raw.subscriptions s USING (subscription_id)
WHERE s.ended_at <> '' AND i.status <> 'void'
  AND i.period_end::timestamptz > s.ended_at::timestamptz
GROUP BY 1;

-- [inv_gaps] Missing billing cycles: per subscription, consecutive (non-void) invoices must
-- chain (next period_start = previous period_end), the first must start at started_at, and
-- the last must cover up to min(ended_at, end of data 2026-12-01).
WITH inv AS (
    SELECT i.*, s.started_at AS sub_start, s.ended_at AS sub_end,
           lag(i.period_end) OVER (PARTITION BY i.subscription_id ORDER BY i.period_start::timestamptz) AS prev_end,
           row_number() OVER (PARTITION BY i.subscription_id ORDER BY i.period_start::timestamptz) AS rn,
           row_number() OVER (PARTITION BY i.subscription_id ORDER BY i.period_start::timestamptz DESC) AS rn_desc
    FROM raw.invoices i
    JOIN raw.subscriptions s USING (subscription_id)
    WHERE i.status <> 'void'
)
SELECT count(*) FILTER (WHERE rn = 1 AND period_start::timestamptz <> sub_start::timestamptz) AS first_not_at_start,
       count(*) FILTER (WHERE rn > 1 AND period_start <> prev_end) AS chain_breaks,
       count(*) FILTER (WHERE rn_desc = 1
                          AND period_end::timestamptz < least(coalesce(nullif(sub_end, '')::timestamptz, 'infinity'),
                                                             timestamptz '2026-12-01')) AS last_period_ends_early
FROM inv;

-- [inv_subs_without_invoice] Subscriptions with no invoice at all.
SELECT count(*) AS n
FROM raw.subscriptions s
WHERE NOT EXISTS (SELECT 1 FROM raw.invoices i WHERE i.subscription_id = s.subscription_id);

-- [inv_failed_active] Failed invoices, and whether the subscription stayed active afterwards
-- (access kept without payment = revenue leakage, not a data error).
SELECT count(*) AS failed_invoices,
       count(*) FILTER (WHERE s.ended_at = '') AS sub_still_active,
       sum(i.amount::numeric) AS amount_failed,
       (array_agg(i.invoice_id ORDER BY i.invoice_id))[1:3] AS examples
FROM raw.invoices i
JOIN raw.subscriptions s USING (subscription_id)
WHERE i.status = 'failed';

-- [inv_refunded] Refunded invoices.
SELECT i.invoice_id, i.subscription_id, i.amount, s.end_reason, s.ended_at
FROM raw.invoices i
JOIN raw.subscriptions s USING (subscription_id)
WHERE i.status = 'refunded';

-- [inv_upgrade_overlap] Upgrades: the old plan's last invoice period overlaps the new plan's
-- first invoice (both charged in full, no proration).
SELECT count(*) AS n, sum(o.amount::numeric) AS old_plan_amount_in_overlap,
       (array_agg(o.invoice_id || '/' || n.invoice_id ORDER BY o.invoice_id))[1:3] AS examples
FROM raw.subscriptions so
JOIN raw.subscriptions sn ON sn.workspace_id = so.workspace_id AND sn.started_at = so.ended_at
JOIN raw.invoices o ON o.subscription_id = so.subscription_id AND o.status <> 'void'
JOIN raw.invoices n ON n.subscription_id = sn.subscription_id AND n.status <> 'void'
WHERE so.end_reason = 'upgraded'
  AND o.period_end::timestamptz > n.period_start::timestamptz
  AND n.period_start = sn.started_at;

-- [inv_range] Issued range (DATA.md: billing goes back to June).
SELECT min(issued_at::timestamptz) AS first_issued, max(issued_at::timestamptz) AS last_issued,
       count(*) FILTER (WHERE issued_at::timestamptz >= '2026-12-01') AS after_data_end
FROM raw.invoices;
