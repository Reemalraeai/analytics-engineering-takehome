-- staging.stg_workspace_plan_history: one row per plan change.
-- Fixes: #5 (two timestamp formats).
-- Note: cancellations are missing from this table (#4); marts derive plan over time
-- from subscriptions instead.

CREATE TABLE staging.stg_workspace_plan_history AS
SELECT
    workspace_id,
    plan,
    CASE
        -- #5: ISO with 'Z' carries its own zone.
        WHEN effective_from ~ 'Z$' THEN effective_from::timestamptz
        -- #5: 'YYYY-MM-DD HH:MM:SS' has no zone; read it as UTC explicitly so the
        -- result never depends on the session time zone.
        ELSE effective_from::timestamp AT TIME ZONE 'UTC'
    END AS effective_from,
    effective_from AS effective_from_raw,
    _source_file,
    _line_no
FROM raw.workspace_plan_history;
