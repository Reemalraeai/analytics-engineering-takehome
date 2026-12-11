-- staging.stg_invoices: one row per invoice, typed.
-- Fixes: none in this table; types only. Void invoices (#29) are kept here with
-- their status and excluded in marts, so they can still be counted.

CREATE TABLE staging.stg_invoices AS
SELECT
    invoice_id,
    workspace_id,
    subscription_id,
    issued_at::timestamptz AS issued_at,
    period_start::timestamptz AS period_start,
    period_end::timestamptz AS period_end,
    amount::numeric AS amount,
    currency,
    status,
    _source_file,
    _line_no
FROM raw.invoices;
