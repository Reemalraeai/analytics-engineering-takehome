-- Test: values that must always be present after cleaning are not NULL, so no value
-- failed to parse or map silently (e.g. a new byok spelling, currency or phone format).
SELECT 'stg_workspaces' AS table_name, workspace_id AS id, 'byok / created_at' AS rule
FROM staging.stg_workspaces WHERE byok IS NULL OR created_at IS NULL OR is_internal IS NULL
UNION ALL
SELECT 'stg_workspace_plan_history', workspace_id, 'effective_from / plan'
FROM staging.stg_workspace_plan_history WHERE effective_from IS NULL OR plan IS NULL
UNION ALL
SELECT 'stg_users', user_id, 'created_at / first_seen_at'
FROM staging.stg_users WHERE created_at IS NULL OR first_seen_at IS NULL
UNION ALL
SELECT 'stg_enrich_runs', run_id, 'timestamps / integers / fields'
FROM staging.stg_enrich_runs
WHERE created_at IS NULL OR started_at IS NULL OR heartbeat_at IS NULL
   OR attempt IS NULL OR requeue_count IS NULL OR row_count IS NULL
   OR fields IS NULL OR cardinality(fields) = 0 OR queue_wait_s IS NULL
UNION ALL
SELECT 'stg_enrich_runs', run_id, 'finished runs have finished_at, unfinished do not'
FROM staging.stg_enrich_runs
WHERE (status IN ('succeeded', 'failed', 'cancelled') AND (finished_at IS NULL OR duration_s IS NULL OR processing_s IS NULL))
   OR (status IN ('abandoned', 'running') AND finished_at IS NOT NULL)
UNION ALL
SELECT 'stg_provider_calls', call_id, 'all columns'
FROM staging.stg_provider_calls
WHERE run_id IS NULL OR workspace_id IS NULL OR provider IS NULL OR field IS NULL OR key_type IS NULL
   OR http_status IS NULL OR outcome IS NULL OR credits IS NULL OR cost_usd IS NULL
   OR latency_ms IS NULL OR called_at IS NULL
UNION ALL
SELECT 'stg_credit_ledger', entry_id, 'at / kind / credits'
FROM staging.stg_credit_ledger WHERE at IS NULL OR kind IS NULL OR credits IS NULL
UNION ALL
SELECT 'stg_product_events', event_id, 'at'
FROM staging.stg_product_events WHERE at IS NULL
UNION ALL
SELECT 'stg_ad_spend', date || ' ' || platform || ' ' || campaign, 'spend_usd'
FROM staging.stg_ad_spend WHERE spend_usd IS NULL OR clicks IS NULL
UNION ALL
SELECT 'stg_signup_attribution', workspace_id, 'signup_at'
FROM staging.stg_signup_attribution WHERE signup_at IS NULL
UNION ALL
SELECT 'stg_subscriptions', subscription_id, 'started_at / price_usd'
FROM staging.stg_subscriptions WHERE started_at IS NULL OR price_usd IS NULL
   OR (ended_at IS NULL) <> (end_reason IS NULL)
UNION ALL
SELECT 'stg_invoices', invoice_id, 'dates / amount'
FROM staging.stg_invoices
WHERE issued_at IS NULL OR period_start IS NULL OR period_end IS NULL OR amount IS NULL
UNION ALL
SELECT 'stg_vendor_people', vendor_person_id, 'full_name / updated_at'
FROM staging.stg_vendor_people WHERE full_name IS NULL OR updated_at IS NULL
UNION ALL
SELECT 'stg_vendor_people_emails', vendor_person_id, 'email'
FROM staging.stg_vendor_people_emails WHERE email IS NULL
UNION ALL
SELECT 'stg_crm_contacts', contact_id, 'phone with digits did not parse'
FROM staging.stg_crm_contacts WHERE phone IS NULL AND phone_raw ~ '[0-9]'
UNION ALL
SELECT 'stg_crm_contacts', contact_id, 'email / name'
FROM staging.stg_crm_contacts WHERE email IS NULL OR first_name IS NULL OR last_name IS NULL
UNION ALL
SELECT 'stg_scraped_profiles', profile_id, 'name / scraped_at / slug'
FROM staging.stg_scraped_profiles WHERE name IS NULL OR scraped_at IS NULL OR linkedin_slug IS NULL;
