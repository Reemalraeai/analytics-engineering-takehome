-- staging.stg_workspaces: one row per workspace.
-- Fixes: #1 (byok spellings), #2 (blank byok), #3 (internal workspaces).
-- plan_current is kept as delivered; it is NOT the plan over time (#4 is handled in marts
-- from subscriptions).

CREATE TABLE staging.stg_workspaces AS
SELECT
    w.workspace_id,
    w.name,
    w.plan AS plan_current,
    CASE
        -- #1: nine spellings of a boolean become true / false.
        WHEN lower(btrim(w.byok)) IN ('true', '1', 'yes') THEN true
        WHEN lower(btrim(w.byok)) IN ('false', '0', 'no') THEN false
        -- #2: blank means false (decision 18: only managed-key calls and ledger
        -- rows, which BYOK workspaces never have).
        WHEN btrim(w.byok) = '' THEN false
        -- Anything else stays NULL, which test_required_not_null reports.
    END AS byok,
    nullif(w.byok, '') AS byok_raw,
    -- #3: internal / test workspaces (decision 19).
    w.workspace_id IN (SELECT workspace_id FROM staging.ref_internal_workspaces) AS is_internal,
    w.created_at::timestamptz AS created_at,
    w._source_file,
    w._line_no
FROM raw.workspaces w;
