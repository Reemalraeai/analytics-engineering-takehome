-- Test: no cleaned text column holds '' or a placeholder (#37, #40).
-- Columns ending in _raw keep the delivered value on purpose and are not checked.
WITH cleaned_values AS (
    SELECT 'stg_crm_contacts' AS table_name, contact_id AS id, col, val
    FROM staging.stg_crm_contacts,
         LATERAL (VALUES ('first_name', first_name), ('last_name', last_name), ('full_name', full_name),
                         ('email', email), ('phone', phone), ('company', company),
                         ('title', title), ('city', city)) v(col, val)
    UNION ALL
    SELECT 'stg_vendor_people', vendor_person_id, col, val
    FROM staging.stg_vendor_people,
         LATERAL (VALUES ('full_name', full_name), ('title', title), ('company', company),
                         ('city', city), ('linkedin_slug', linkedin_slug)) v(col, val)
    UNION ALL
    SELECT 'stg_vendor_people_emails', vendor_person_id, 'email', email
    FROM staging.stg_vendor_people_emails
    UNION ALL
    SELECT 'stg_scraped_profiles', profile_id, col, val
    FROM staging.stg_scraped_profiles,
         LATERAL (VALUES ('name', name), ('title', title), ('company', company),
                         ('city', city), ('linkedin_slug', linkedin_slug)) v(col, val)
    UNION ALL
    SELECT 'stg_signup_attribution', workspace_id, col, val
    FROM staging.stg_signup_attribution,
         LATERAL (VALUES ('first_utm_source', first_utm_source), ('first_utm_medium', first_utm_medium),
                         ('first_utm_campaign', first_utm_campaign), ('first_referrer', first_referrer),
                         ('last_utm_source', last_utm_source), ('last_utm_medium', last_utm_medium),
                         ('last_utm_campaign', last_utm_campaign)) v(col, val)
)
SELECT table_name, id, col, val
FROM cleaned_values
WHERE lower(btrim(val)) IN ('', '-', 'n/a', 'null');
