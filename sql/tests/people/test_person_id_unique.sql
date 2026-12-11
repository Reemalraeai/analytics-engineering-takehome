-- Test: person_id is unique and never NULL in people.person.
-- Returns one row per duplicated or NULL person_id.

SELECT person_id, count(*) AS n
FROM people.person
GROUP BY person_id
HAVING count(*) > 1 OR person_id IS NULL;
