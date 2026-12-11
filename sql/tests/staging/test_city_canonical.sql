-- Test: every real location maps to a canonical city, and every city is canonical (#41).
-- A location that is present (not NULL, not a placeholder) but has no city is unmapped.
SELECT 'stg_vendor_people' AS table_name, vendor_person_id AS id, location_raw AS raw_value, city
FROM staging.stg_vendor_people
WHERE (location_raw IS NOT NULL AND city IS NULL)
   OR city NOT IN (SELECT city FROM staging.map_city)
UNION ALL
SELECT 'stg_crm_contacts', contact_id, city_raw, city
FROM staging.stg_crm_contacts
WHERE (lower(btrim(city_raw)) NOT IN ('', '-', 'n/a', 'null') AND city IS NULL)
   OR city NOT IN (SELECT city FROM staging.map_city)
UNION ALL
SELECT 'stg_scraped_profiles', profile_id, location_raw, city
FROM staging.stg_scraped_profiles
WHERE (location_raw IS NOT NULL AND city IS NULL)
   OR city NOT IN (SELECT city FROM staging.map_city);
