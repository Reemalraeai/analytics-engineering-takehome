-- Test: every LinkedIn slug has the normalised form 'linkedin.com/in/<lower-case slug>'
-- (#32, #33), so vendor and scraped profiles compare equal.
SELECT 'stg_vendor_people' AS table_name, vendor_person_id AS id, linkedin_url_raw AS raw_value, linkedin_slug
FROM staging.stg_vendor_people
WHERE linkedin_url_raw IS NOT NULL AND linkedin_slug !~ '^linkedin\.com/in/[a-z0-9-]+$'
UNION ALL
SELECT 'stg_scraped_profiles', profile_id, profile_url_raw, linkedin_slug
FROM staging.stg_scraped_profiles
WHERE linkedin_slug !~ '^linkedin\.com/in/[a-z0-9-]+$';
