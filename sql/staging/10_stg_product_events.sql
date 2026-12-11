-- staging.stg_product_events: one row per product analytics event.
-- Fixes: #21 (local times with a UTC offset).
-- #22 (events don't match runs one-to-one): enrich_runs stays the source of truth for runs.

CREATE TABLE staging.stg_product_events AS
SELECT
    event_id,
    workspace_id,
    user_id,
    event,
    -- #21: the cast applies the offset, so 'at' is the true instant. Dates cut from
    -- it use the session time zone, which the build sets to UTC.
    at::timestamptz AS at,
    at AS at_raw,
    substring(at FROM '([+-][0-9]{2}:[0-9]{2}|Z)$') AS utc_offset,
    _source_file,
    _line_no
FROM raw.product_events;
