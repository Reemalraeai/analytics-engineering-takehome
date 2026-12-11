-- Test: every source record appears exactly once in people.person_source_map, the map
-- holds nothing that isn't a staging record, every row has a person_id, and the counts
-- are 2,165 vendor + 1,259 crm + 1,542 scraped = 4,966.
-- Returns one row per problem.

WITH expected AS (
    SELECT 'vendor' AS source, vendor_person_id AS record_id FROM staging.stg_vendor_people
    UNION ALL
    SELECT 'crm', contact_id FROM staging.stg_crm_contacts
    UNION ALL
    SELECT 'scraped', profile_id FROM staging.stg_scraped_profiles
),
mapped AS (
    SELECT source, record_id, count(*) AS n
    FROM people.person_source_map
    GROUP BY source, record_id
)
-- Missing from the map, or mapped more than once.
SELECT 'missing or repeated' AS problem, e.source, e.record_id, coalesce(m.n, 0) AS n
FROM expected e
LEFT JOIN mapped m USING (source, record_id)
WHERE coalesce(m.n, 0) <> 1

UNION ALL
-- In the map but not a staging record.
SELECT 'not a staging record', m.source, m.record_id, m.n
FROM mapped m
LEFT JOIN expected e USING (source, record_id)
WHERE e.record_id IS NULL

UNION ALL
-- Mapped to no person.
SELECT 'no person_id', source, record_id, 1
FROM people.person_source_map
WHERE person_id IS NULL

UNION ALL
-- Row count per source and in total, against the known input sizes.
SELECT 'wrong row count', x.source, NULL, coalesce(c.n, 0)
FROM (VALUES ('vendor', 2165), ('crm', 1259), ('scraped', 1542), ('total', 4966)) AS x(source, expected_n)
LEFT JOIN (
    SELECT source, count(*) AS n FROM people.person_source_map GROUP BY source
    UNION ALL
    SELECT 'total', count(*) FROM people.person_source_map
) c USING (source)
WHERE coalesce(c.n, 0) <> x.expected_n;
