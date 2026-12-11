-- Rule 2 (linkedin): two records are the same person when they have the same
-- LinkedIn slug. Staging normalises both URL styles to 'linkedin.com/in/<slug>'
-- (#32, #33); raw URLs would give 0 vendor<->scraped matches.
-- Links vendor<->vendor (#30) and vendor<->scraped. The CRM has no LinkedIn URL.

WITH slugs AS (
    SELECT 'vendor' AS source, vendor_person_id AS record_id, linkedin_slug
    FROM staging.stg_vendor_people
    WHERE linkedin_slug IS NOT NULL
    UNION ALL
    SELECT 'scraped', profile_id, linkedin_slug
    FROM staging.stg_scraped_profiles
    WHERE linkedin_slug IS NOT NULL
)
SELECT
    a.source        AS source_a,
    a.record_id     AS record_a,
    b.source        AS source_b,
    b.record_id     AS record_b,
    a.linkedin_slug AS match_value
FROM slugs a
-- #30: a shared slug also links vendor duplicates (vendor<->vendor) into one person.
JOIN slugs b
  ON a.linkedin_slug = b.linkedin_slug
 -- Each unordered pair once (and no record paired with itself).
 AND (a.source, a.record_id) < (b.source, b.record_id);
