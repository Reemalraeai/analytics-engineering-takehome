-- Test: every person has at least one source record, every mapped person_id exists in
-- people.person, and n_records matches the map.
-- Returns one row per problem.

WITH mapped AS (
    SELECT person_id, count(*) AS n
    FROM people.person_source_map
    GROUP BY person_id
)
-- A person with no records, or whose n_records disagrees with the map.
SELECT 'records missing or miscounted' AS problem, p.person_id, p.n_records, coalesce(m.n, 0) AS mapped_records
FROM people.person p
LEFT JOIN mapped m USING (person_id)
WHERE coalesce(m.n, 0) = 0 OR p.n_records <> m.n

UNION ALL
-- A person_id in the map with no row in people.person.
SELECT 'mapped person missing from person', m.person_id, NULL, m.n
FROM mapped m
LEFT JOIN people.person p USING (person_id)
WHERE p.person_id IS NULL;
