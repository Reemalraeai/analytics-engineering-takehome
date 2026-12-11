-- Test: every real title maps to a canonical title, and every title is canonical (#42).
-- A title that is present (not NULL, not a placeholder) but has no mapping is unmapped.
SELECT 'stg_vendor_people' AS table_name, vendor_person_id AS id, job_title_raw AS raw_value, title
FROM staging.stg_vendor_people
WHERE (job_title_raw IS NOT NULL AND title IS NULL)
   OR title NOT IN (SELECT title FROM staging.map_title)
UNION ALL
SELECT 'stg_crm_contacts', contact_id, title_raw, title
FROM staging.stg_crm_contacts
WHERE (lower(btrim(title_raw)) NOT IN ('', '-', 'n/a', 'null') AND title IS NULL)
   OR title NOT IN (SELECT title FROM staging.map_title)
UNION ALL
SELECT 'stg_scraped_profiles', profile_id, title_raw, title
FROM staging.stg_scraped_profiles
WHERE (title_raw IS NOT NULL AND title IS NULL)
   OR title NOT IN (SELECT title FROM staging.map_title);
