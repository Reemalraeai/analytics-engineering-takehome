-- Profiling: raw.credit_ledger (read-only).
-- byok is normalised inline here only to be able to compare (true/1/yes = BYOK).
SET TIME ZONE 'UTC';

-- [led_dup_id] Is entry_id unique?
SELECT count(*) - count(DISTINCT entry_id) AS duplicate_ids
FROM raw.credit_ledger;

-- [led_full_dup] Same run + kind more than once (duplicate postings).
SELECT count(*) AS n
FROM (SELECT run_id, kind FROM raw.credit_ledger GROUP BY 1, 2 HAVING count(*) > 1) d;

-- [led_blanks] Empty strings per column.
SELECT
    count(*) FILTER (WHERE workspace_id = '') AS workspace_id,
    count(*) FILTER (WHERE run_id = '')       AS run_id,
    count(*) FILTER (WHERE at = '')           AS at,
    count(*) FILTER (WHERE kind = '')         AS kind,
    count(*) FILTER (WHERE credits = '')      AS credits
FROM raw.credit_ledger;

-- [led_kind_values] Kinds and credit ranges (credits are always positive; kind gives the sign).
SELECT kind, count(*) AS n,
       count(*) FILTER (WHERE credits !~ '^[0-9]+$') AS not_whole_number,
       min(credits::int) AS min_credits, max(credits::int) AS max_credits
FROM raw.credit_ledger
GROUP BY kind
ORDER BY n DESC;

-- [led_orphans] run_id not in enrich_runs, or workspace differs from the run's workspace.
SELECT count(*) FILTER (WHERE r.run_id IS NULL) AS unknown_run,
       count(*) FILTER (WHERE r.run_id IS NOT NULL AND r.workspace_id <> l.workspace_id) AS workspace_mismatch
FROM raw.credit_ledger l
LEFT JOIN raw.enrich_runs r USING (run_id);

-- [led_balance] Per run: charge + release = reserve?
WITH per_run AS (
    SELECT run_id,
           coalesce(sum(credits::int) FILTER (WHERE kind = 'reserve'), 0) AS reserved,
           coalesce(sum(credits::int) FILTER (WHERE kind = 'charge'), 0)  AS charged,
           coalesce(sum(credits::int) FILTER (WHERE kind = 'release'), 0) AS released,
           count(*) FILTER (WHERE kind = 'reserve') AS n_reserve,
           count(*) FILTER (WHERE kind IN ('charge', 'release')) AS n_settle
    FROM raw.credit_ledger
    GROUP BY run_id
)
SELECT count(*) AS runs_in_ledger,
       count(*) FILTER (WHERE n_reserve <> 1) AS not_exactly_one_reserve,
       count(*) FILTER (WHERE n_settle > 0 AND charged + released <> reserved) AS unbalanced,
       count(*) FILTER (WHERE n_settle = 0) AS reserve_never_settled,
       sum(reserved) FILTER (WHERE n_settle = 0) AS credits_held_by_unsettled
FROM per_run;

-- [led_unsettled_by_status] Reserves with no charge/release, by run status.
SELECT lower(r.status) AS status, count(*) AS runs, sum(l.credits::int) AS credits_reserved,
       (array_agg(r.run_id ORDER BY r.run_id))[1:3] AS examples
FROM raw.credit_ledger l
JOIN raw.enrich_runs r USING (run_id)
WHERE l.kind = 'reserve'
  AND NOT EXISTS (SELECT 1 FROM raw.credit_ledger x
                  WHERE x.run_id = l.run_id AND x.kind IN ('charge', 'release'))
GROUP BY 1;

-- [led_reserve_formula] reserve = row_count x sum of field weights (phone = 10, others = 1).
SELECT count(*) FILTER (WHERE l.credits::int = expected) AS matches,
       count(*) FILTER (WHERE l.credits::int <> expected) AS differs
FROM raw.credit_ledger l
JOIN raw.enrich_runs r USING (run_id),
LATERAL (SELECT r.row_count::int * sum(CASE WHEN f = 'phone' THEN 10 ELSE 1 END) AS expected
         FROM jsonb_array_elements_text(r.request_json::jsonb -> 'fields') f) e
WHERE l.kind = 'reserve';

-- [led_timing] Ledger timestamps vs run timestamps (reserve at created_at, settle at finished_at).
SELECT l.kind,
       count(*) FILTER (WHERE l.at = r.created_at)  AS at_created,
       count(*) FILTER (WHERE l.at = r.finished_at) AS at_finished,
       count(*) FILTER (WHERE l.at <> r.created_at AND l.at <> r.finished_at) AS other
FROM raw.credit_ledger l
JOIN raw.enrich_runs r USING (run_id)
GROUP BY l.kind;

-- [led_charge_on_failed] Charges > 0 on failed / error / cancelled runs.
SELECT lower(r.status) AS status, count(DISTINCT r.run_id) AS runs_charged, sum(l.credits::int) AS credits_charged,
       (array_agg(r.run_id ORDER BY r.run_id))[1:3] AS examples
FROM raw.credit_ledger l
JOIN raw.enrich_runs r USING (run_id)
WHERE l.kind = 'charge' AND l.credits::int > 0
  AND lower(r.status) IN ('failed', 'error', 'cancelled', 'canceled')
GROUP BY 1;

-- [led_charge_on_failed_total] Same, all non-success statuses together.
SELECT count(DISTINCT r.run_id) AS runs_charged, sum(l.credits::int) AS credits_charged
FROM raw.credit_ledger l
JOIN raw.enrich_runs r USING (run_id)
WHERE l.kind = 'charge' AND l.credits::int > 0
  AND lower(r.status) IN ('failed', 'error', 'cancelled', 'canceled');

-- [led_charge_vs_calls] Charge vs credits on the run's provider calls (duplicate call rows
-- removed first). Shows whether ledger and call log agree.
WITH calls AS (
    SELECT DISTINCT ON (coalesce(payload->>'id', payload->>'call_id'))
           coalesce(payload->>'run', payload->>'run_id') AS run_id,
           coalesce(payload->>'credits', payload->>'credits_charged')::int AS credits
    FROM raw.provider_calls
    ORDER BY coalesce(payload->>'id', payload->>'call_id')
),
per_run AS (SELECT run_id, sum(credits) AS call_credits FROM calls GROUP BY run_id)
SELECT (l.credits::int = p.call_credits) AS agrees,
       count(*) AS runs,
       min(r.created_at) AS first_created, max(r.created_at) AS last_created,
       (array_agg(l.run_id ORDER BY l.run_id))[1:3] AS examples
FROM raw.credit_ledger l
JOIN per_run p USING (run_id)
JOIN raw.enrich_runs r USING (run_id)
WHERE l.kind = 'charge'
GROUP BY 1;

-- [led_refunds] Refunds: which runs, and refund vs charge.
SELECT lower(r.status) AS status, count(*) AS refunds, sum(f.credits::int) AS credits_refunded,
       count(*) FILTER (WHERE f.credits::int > c.credits::int) AS refund_above_charge,
       count(*) FILTER (WHERE f.credits::int = c.credits::int) AS refund_equals_charge,
       min(f.at::timestamptz - r.finished_at::timestamptz) AS min_delay,
       max(f.at::timestamptz - r.finished_at::timestamptz) AS max_delay,
       (array_agg(r.run_id ORDER BY r.run_id))[1:3] AS examples
FROM raw.credit_ledger f
JOIN raw.enrich_runs r USING (run_id)
LEFT JOIN raw.credit_ledger c ON c.run_id = f.run_id AND c.kind = 'charge'
WHERE f.kind = 'refund'
GROUP BY 1;

-- [led_byok] Ledger rows for BYOK workspaces (BYOK runs should use no credits).
SELECT CASE WHEN lower(w.byok) IN ('true', '1', 'yes') THEN 'byok'
            WHEN w.byok = '' THEN 'blank'
            ELSE 'managed' END AS byok_group,
       count(*) AS ledger_rows, count(DISTINCT l.run_id) AS runs
FROM raw.credit_ledger l
JOIN raw.workspaces w USING (workspace_id)
GROUP BY 1;

-- [led_runs_missing] Executed (non-free-repeat) runs of non-BYOK workspaces with no ledger rows.
-- A run is a candidate free repeat if it has no provider calls (see 04 run_free_repeats).
SELECT count(*) AS n, (array_agg(r.run_id ORDER BY r.run_id))[1:3] AS examples
FROM raw.enrich_runs r
JOIN raw.workspaces w USING (workspace_id)
WHERE lower(w.byok) NOT IN ('true', '1', 'yes')
  AND EXISTS (SELECT 1 FROM raw.provider_calls c WHERE coalesce(c.payload->>'run', c.payload->>'run_id') = r.run_id)
  AND NOT EXISTS (SELECT 1 FROM raw.credit_ledger l WHERE l.run_id = r.run_id);

-- [led_free_plan] Credits charged to workspaces on the free plan at run time
-- (expected: credits are used but given away; usd_per_credit = 0).
SELECT h.plan, count(*) AS charges, sum(l.credits::int) AS credits
FROM raw.credit_ledger l
JOIN raw.enrich_runs r USING (run_id)
JOIN LATERAL (
    SELECT plan FROM raw.workspace_plan_history h
    WHERE h.workspace_id = r.workspace_id AND h.effective_from::timestamptz <= r.created_at::timestamptz
    ORDER BY h.effective_from::timestamptz DESC LIMIT 1
) h ON true
WHERE l.kind = 'charge'
GROUP BY h.plan
ORDER BY h.plan;
