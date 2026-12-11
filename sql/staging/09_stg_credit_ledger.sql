-- staging.stg_credit_ledger: one row per credit posting, typed.
-- Fixes: none in this table (clean in profiling); types only.
-- #11 (unsettled reserves on abandoned runs) and #12 (charges on failed runs) are
-- handled in marts: revenue = charges - refunds, partial charges reported separately.

CREATE TABLE staging.stg_credit_ledger AS
SELECT
    entry_id,
    workspace_id,
    run_id,
    at::timestamptz AS at,
    kind,
    -- Always positive; kind (reserve / charge / release / refund) gives the meaning.
    credits::int AS credits,
    _source_file,
    _line_no
FROM raw.credit_ledger;
