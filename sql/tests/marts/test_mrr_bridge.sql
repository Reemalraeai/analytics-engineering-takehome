-- The MRR bridge holds:
--   1. mrr_start + new + reactivation + expansion - contraction - churn = mrr_end, every month;
--   2. each month starts where the previous one ended;
--   3. q4 and q7 agree on MRR at month end.
-- Amounts are rounded to cents, so differences up to 0.05 USD are rounding.

SELECT month, 'movements do not explain the change' AS problem,
       mrr_start_usd + new_usd + reactivation_usd + expansion_usd - contraction_usd - churn_usd AS expected,
       mrr_end_usd AS actual
FROM marts.q7_mrr_monthly
WHERE abs(mrr_start_usd + new_usd + reactivation_usd + expansion_usd - contraction_usd - churn_usd - mrr_end_usd) > 0.05
UNION ALL
SELECT month, 'start differs from previous end', prev_end, mrr_start_usd
FROM (
    SELECT month, mrr_start_usd, lag(mrr_end_usd) OVER (ORDER BY month) AS prev_end
    FROM marts.q7_mrr_monthly
) x
WHERE prev_end IS NOT NULL AND abs(prev_end - mrr_start_usd) > 0.05
UNION ALL
SELECT q7.month, 'q4 and q7 MRR differ', q4.mrr_month_end_usd, q7.mrr_end_usd
FROM marts.q7_mrr_monthly q7
JOIN marts.q4_monthly_growth q4 ON q4.month = q7.month
WHERE abs(q4.mrr_month_end_usd - q7.mrr_end_usd) > 0.05;
