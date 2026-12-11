-- Test: no person has two different names once accents and case are ignored
-- (name_key, computed in merge_people.py: 'Zoë' = 'Zoe', 'José' = 'Jose').
-- Names agree on every vendor/CRM email match and LinkedIn matches differ only by
-- accents, so a mismatch here is a wrong merge to investigate.
-- Returns one row per offending person, with each record's name; the runner shows all.

SELECT
    person_id,
    array_agg(DISTINCT name_key ORDER BY name_key) AS name_keys,
    array_agg(source || ':' || record_id || ' = ' || full_name ORDER BY source, record_id) AS records
FROM people.source_record
WHERE name_key IS NOT NULL
GROUP BY person_id
HAVING count(DISTINCT name_key) > 1;
