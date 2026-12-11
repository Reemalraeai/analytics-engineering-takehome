-- people.person: the golden record, one row per person, built from people.source_record.
--
-- Each field is picked from the person's records with DISTINCT ON plus an ORDER BY
-- that encodes the rule. Ties always end on record_id so every rebuild picks the
-- same record. NULLS LAST keeps a record with no timestamp from winning "latest".
-- record_id uses COLLATE "C" so ties break the same way on any server locale.

CREATE TABLE people.person AS
WITH

-- full_name: vendor first (it keeps accents, e.g. 'Zoë'), then CRM, then scraped.
-- Within a source, the most recently updated record.
name_pick AS (
    SELECT DISTINCT ON (person_id)
        person_id, full_name, source AS name_source
    FROM people.source_record
    WHERE full_name IS NOT NULL
    ORDER BY person_id,
             CASE source WHEN 'vendor' THEN 1 WHEN 'crm' THEN 2 ELSE 3 END,
             updated_at DESC NULLS LAST, record_id COLLATE "C"
),

-- primary_email: a vendor work email, then the CRM email, then a vendor personal email.
-- A work address is the one a B2B contact should be reached on; the personal
-- address is kept as a last resort so a person with only that still has one.
email_candidates AS (
    SELECT person_id, source, record_id, updated_at, email,
           CASE source WHEN 'vendor' THEN 1 ELSE 2 END AS preference
    FROM people.source_record
    WHERE email IS NOT NULL
    UNION ALL
    SELECT person_id, source, record_id, updated_at, personal_email, 3
    FROM people.source_record
    WHERE personal_email IS NOT NULL
),
email_pick AS (
    SELECT DISTINCT ON (person_id)
        person_id, email AS primary_email, source AS email_source
    FROM email_candidates
    ORDER BY person_id, preference, updated_at DESC NULLS LAST, record_id COLLATE "C"
),

-- phone: only the CRM has phones. A number on the CRM records of more than one
-- person is a shared test number (#39), not this person's phone, so it is never
-- used. The most recent number that is the person's own wins; a person whose
-- CRM numbers are all shared gets NULL.
-- #39: numbers held by more than one person are dropped from the golden record.
shared_phones AS (
    SELECT phone
    FROM people.source_record
    WHERE phone IS NOT NULL
    GROUP BY phone
    HAVING count(DISTINCT person_id) > 1
),
phone_pick AS (
    SELECT DISTINCT ON (person_id)
        person_id, phone, source AS phone_source
    FROM people.source_record
    WHERE phone IS NOT NULL
      AND phone NOT IN (SELECT phone FROM shared_phones)
    ORDER BY person_id, updated_at DESC NULLS LAST, record_id COLLATE "C"
),

-- linkedin_slug: vendor, then scraped. The tests guarantee at most one slug per person.
slug_pick AS (
    SELECT DISTINCT ON (person_id)
        person_id, linkedin_slug
    FROM people.source_record
    WHERE linkedin_slug IS NOT NULL
    ORDER BY person_id,
             CASE source WHEN 'vendor' THEN 1 ELSE 2 END,
             updated_at DESC NULLS LAST, record_id COLLATE "C"
),

-- title, company, city: people change jobs and move, so the most recently
-- updated record that has a value wins, whatever its source. Each field is
-- picked on its own, so a newer record with no city doesn't blank the city.
-- On equal timestamps: vendor, then CRM, then scraped.
title_pick AS (
    SELECT DISTINCT ON (person_id) person_id, title, source AS title_source
    FROM people.source_record
    WHERE title IS NOT NULL
    ORDER BY person_id, updated_at DESC NULLS LAST,
             CASE source WHEN 'vendor' THEN 1 WHEN 'crm' THEN 2 ELSE 3 END,
             record_id COLLATE "C"
),
company_pick AS (
    SELECT DISTINCT ON (person_id) person_id, company, source AS company_source
    FROM people.source_record
    WHERE company IS NOT NULL
    ORDER BY person_id, updated_at DESC NULLS LAST,
             CASE source WHEN 'vendor' THEN 1 WHEN 'crm' THEN 2 ELSE 3 END,
             record_id COLLATE "C"
),
city_pick AS (
    SELECT DISTINCT ON (person_id) person_id, city, source AS city_source
    FROM people.source_record
    WHERE city IS NOT NULL
    ORDER BY person_id, updated_at DESC NULLS LAST,
             CASE source WHEN 'vendor' THEN 1 WHEN 'crm' THEN 2 ELSE 3 END,
             record_id COLLATE "C"
),

-- Every person in the map, with how many records and which sources they come from.
people_list AS (
    SELECT
        person_id,
        count(*) AS n_records,
        array_agg(DISTINCT source ORDER BY source) AS sources
    FROM people.person_source_map
    GROUP BY person_id
)

SELECT
    p.person_id,
    n.full_name,
    e.primary_email,
    ph.phone,
    s.linkedin_slug,
    t.title,
    co.company,
    ci.city,
    p.n_records,
    p.sources,
    n.name_source,
    e.email_source,
    ph.phone_source,
    t.title_source,
    co.company_source,
    ci.city_source
FROM people_list p
LEFT JOIN name_pick    n  ON n.person_id  = p.person_id
LEFT JOIN email_pick   e  ON e.person_id  = p.person_id
LEFT JOIN phone_pick   ph ON ph.person_id = p.person_id
LEFT JOIN slug_pick    s  ON s.person_id  = p.person_id
LEFT JOIN title_pick   t  ON t.person_id  = p.person_id
LEFT JOIN company_pick co ON co.person_id = p.person_id
LEFT JOIN city_pick    ci ON ci.person_id = p.person_id
ORDER BY p.person_id;
