-- Test: every staging and reference table has a unique, non-null primary key.
-- Returns one row per duplicated or NULL key.
SELECT 'ref_internal_workspaces' AS table_name, workspace_id AS key, count(*) AS n
FROM staging.ref_internal_workspaces GROUP BY 2 HAVING count(*) > 1 OR workspace_id IS NULL
UNION ALL
SELECT 'map_channel', source_type || ':' || source_value, count(*)
FROM staging.map_channel GROUP BY source_type, source_value
HAVING count(*) > 1 OR source_type IS NULL OR source_value IS NULL
UNION ALL
SELECT 'map_city', variant, count(*)
FROM staging.map_city GROUP BY variant HAVING count(*) > 1 OR variant IS NULL
UNION ALL
SELECT 'map_title', variant, count(*)
FROM staging.map_title GROUP BY variant HAVING count(*) > 1 OR variant IS NULL
UNION ALL
SELECT 'stg_plans', plan, count(*)
FROM staging.stg_plans GROUP BY plan HAVING count(*) > 1 OR plan IS NULL
UNION ALL
SELECT 'stg_provider_quotas', provider || ' ' || month, count(*)
FROM staging.stg_provider_quotas GROUP BY provider, month
HAVING count(*) > 1 OR provider IS NULL OR month IS NULL
UNION ALL
SELECT 'stg_workspaces', workspace_id, count(*)
FROM staging.stg_workspaces GROUP BY workspace_id HAVING count(*) > 1 OR workspace_id IS NULL
UNION ALL
SELECT 'stg_workspace_plan_history', workspace_id || ' ' || effective_from, count(*)
FROM staging.stg_workspace_plan_history GROUP BY workspace_id, effective_from
HAVING count(*) > 1 OR workspace_id IS NULL OR effective_from IS NULL
UNION ALL
SELECT 'stg_subscriptions', subscription_id, count(*)
FROM staging.stg_subscriptions GROUP BY subscription_id HAVING count(*) > 1 OR subscription_id IS NULL
UNION ALL
SELECT 'stg_invoices', invoice_id, count(*)
FROM staging.stg_invoices GROUP BY invoice_id HAVING count(*) > 1 OR invoice_id IS NULL
UNION ALL
SELECT 'stg_provider_calls', call_id, count(*)
FROM staging.stg_provider_calls GROUP BY call_id HAVING count(*) > 1 OR call_id IS NULL
UNION ALL
SELECT 'stg_enrich_runs', run_id, count(*)
FROM staging.stg_enrich_runs GROUP BY run_id HAVING count(*) > 1 OR run_id IS NULL
UNION ALL
SELECT 'stg_credit_ledger', entry_id, count(*)
FROM staging.stg_credit_ledger GROUP BY entry_id HAVING count(*) > 1 OR entry_id IS NULL
UNION ALL
SELECT 'stg_product_events', event_id, count(*)
FROM staging.stg_product_events GROUP BY event_id HAVING count(*) > 1 OR event_id IS NULL
UNION ALL
SELECT 'stg_users', user_id, count(*)
FROM staging.stg_users GROUP BY user_id HAVING count(*) > 1 OR user_id IS NULL
UNION ALL
SELECT 'stg_ad_spend', date || ' ' || platform || ' ' || campaign, count(*)
FROM staging.stg_ad_spend GROUP BY date, platform, campaign
HAVING count(*) > 1 OR date IS NULL OR platform IS NULL OR campaign IS NULL
UNION ALL
SELECT 'stg_signup_attribution', workspace_id, count(*)
FROM staging.stg_signup_attribution GROUP BY workspace_id HAVING count(*) > 1 OR workspace_id IS NULL
UNION ALL
SELECT 'stg_vendor_people', vendor_person_id, count(*)
FROM staging.stg_vendor_people GROUP BY vendor_person_id HAVING count(*) > 1 OR vendor_person_id IS NULL
UNION ALL
SELECT 'stg_vendor_people_emails', vendor_person_id || ' #' || email_position, count(*)
FROM staging.stg_vendor_people_emails GROUP BY vendor_person_id, email_position
HAVING count(*) > 1 OR vendor_person_id IS NULL OR email_position IS NULL
UNION ALL
SELECT 'stg_crm_contacts', contact_id, count(*)
FROM staging.stg_crm_contacts GROUP BY contact_id HAVING count(*) > 1 OR contact_id IS NULL
UNION ALL
SELECT 'stg_scraped_profiles', profile_id, count(*)
FROM staging.stg_scraped_profiles GROUP BY profile_id HAVING count(*) > 1 OR profile_id IS NULL;
