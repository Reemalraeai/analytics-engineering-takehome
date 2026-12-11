-- Test: no person holds two different LinkedIn slugs. A LinkedIn profile belongs to one
-- person, so two slugs in one person means two people were merged.
-- Returns one row per offending person, with the slugs and the records holding them.

SELECT
    person_id,
    array_agg(DISTINCT linkedin_slug ORDER BY linkedin_slug) AS slugs,
    array_agg(source || ':' || record_id ORDER BY source, record_id) AS records
FROM people.source_record
WHERE linkedin_slug IS NOT NULL
GROUP BY person_id
HAVING count(DISTINCT linkedin_slug) > 1;
