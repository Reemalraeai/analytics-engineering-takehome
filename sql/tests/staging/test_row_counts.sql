-- Test: no rows silently lost or duplicated (e.g. by a join). Every staging table has
-- as many rows as its raw source, except:
--   stg_provider_calls       = raw rows - 2,159 exact duplicates (#18)
--   stg_vendor_people_emails = number of emails across all vendor records (#31)
WITH counts AS (
    SELECT 'stg_plans' AS table_name,
           (SELECT count(*) FROM staging.stg_plans) AS staged,
           (SELECT count(*) FROM raw.plans) AS expected
    UNION ALL SELECT 'stg_provider_quotas',
           (SELECT count(*) FROM staging.stg_provider_quotas), (SELECT count(*) FROM raw.provider_quotas)
    UNION ALL SELECT 'stg_workspaces',
           (SELECT count(*) FROM staging.stg_workspaces), (SELECT count(*) FROM raw.workspaces)
    UNION ALL SELECT 'stg_workspace_plan_history',
           (SELECT count(*) FROM staging.stg_workspace_plan_history), (SELECT count(*) FROM raw.workspace_plan_history)
    UNION ALL SELECT 'stg_subscriptions',
           (SELECT count(*) FROM staging.stg_subscriptions), (SELECT count(*) FROM raw.subscriptions)
    UNION ALL SELECT 'stg_invoices',
           (SELECT count(*) FROM staging.stg_invoices), (SELECT count(*) FROM raw.invoices)
    UNION ALL SELECT 'stg_provider_calls',
           (SELECT count(*) FROM staging.stg_provider_calls), (SELECT count(*) - 2159 FROM raw.provider_calls)
    UNION ALL SELECT 'stg_enrich_runs',
           (SELECT count(*) FROM staging.stg_enrich_runs), (SELECT count(*) FROM raw.enrich_runs)
    UNION ALL SELECT 'stg_credit_ledger',
           (SELECT count(*) FROM staging.stg_credit_ledger), (SELECT count(*) FROM raw.credit_ledger)
    UNION ALL SELECT 'stg_product_events',
           (SELECT count(*) FROM staging.stg_product_events), (SELECT count(*) FROM raw.product_events)
    UNION ALL SELECT 'stg_users',
           (SELECT count(*) FROM staging.stg_users), (SELECT count(*) FROM raw.users)
    UNION ALL SELECT 'stg_ad_spend',
           (SELECT count(*) FROM staging.stg_ad_spend), (SELECT count(*) FROM raw.ad_spend)
    UNION ALL SELECT 'stg_signup_attribution',
           (SELECT count(*) FROM staging.stg_signup_attribution), (SELECT count(*) FROM raw.signup_attribution)
    UNION ALL SELECT 'stg_vendor_people',
           (SELECT count(*) FROM staging.stg_vendor_people), (SELECT count(*) FROM raw.vendor_people)
    UNION ALL SELECT 'stg_vendor_people_emails',
           (SELECT count(*) FROM staging.stg_vendor_people_emails),
           (SELECT sum(jsonb_array_length(payload->'emails')) FROM raw.vendor_people)
    UNION ALL SELECT 'stg_crm_contacts',
           (SELECT count(*) FROM staging.stg_crm_contacts), (SELECT count(*) FROM raw.crm_contacts)
    UNION ALL SELECT 'stg_scraped_profiles',
           (SELECT count(*) FROM staging.stg_scraped_profiles), (SELECT count(*) FROM raw.scraped_profiles)
)
SELECT table_name, staged, expected
FROM counts
WHERE staged <> expected;
