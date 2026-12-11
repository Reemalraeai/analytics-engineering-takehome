-- Q5 "How many unique people do we actually have, and which source should we trust for what?"
-- Built from schema people (decisions 36-42): people.person (one row per person),
-- people.source_record (every source record with its person_id and normalised fields).
-- Fields: email, linkedin, phone, title, company, city.
--   email: vendor = work email, else personal (#31); CRM = the contact's email (#34).
--   phone: CRM only. A number on the records of more than one person is a shared test
--          number (#39), so it does not count as a value here (same rule as decision 40).
-- Freshness and "latest" use updated_at (vendor, CRM) or scraped_at (scraped).
-- End of data = 2026-12-01 00:00 UTC.

-- Unique people by the combination of sources they appear in.
CREATE TABLE marts.q5_source_overlap AS
SELECT
    array_to_string(sources, ' + ') AS source_combo,
    cardinality(sources) AS n_sources,
    count(*) AS persons,
    sum(n_records) AS records
FROM people.person
GROUP BY sources;

-- One row per source record and field, used by the tables below.
CREATE TABLE marts.q5_field_values AS
WITH shared_phones AS (
    -- #39: shared test numbers.
    SELECT phone
    FROM people.source_record
    WHERE phone IS NOT NULL
    GROUP BY phone
    HAVING count(DISTINCT person_id) > 1
)
SELECT
    r.person_id,
    r.source,
    r.record_id,
    r.updated_at,
    f.field,
    f.value,
    -- Comparison form: case and spaces ignored. Titles and cities are already canonical (#41, #42).
    lower(btrim(f.value)) AS value_key
FROM people.source_record r
CROSS JOIN LATERAL (VALUES
    ('email',    coalesce(r.email, r.personal_email)),
    ('linkedin', r.linkedin_slug),
    ('phone',    CASE WHEN r.phone IN (SELECT phone FROM shared_phones) THEN NULL ELSE r.phone END),
    ('title',    r.title),
    ('company',  r.company),
    ('city',     r.city)
) AS f(field, value);

-- Coverage: how often each source has a value for each field.
CREATE TABLE marts.q5_field_coverage AS
SELECT
    source,
    field,
    count(*) AS records,
    count(value) AS records_with_value,
    round(100.0 * count(value) / count(*), 1) AS record_coverage_pct,
    count(DISTINCT person_id) AS persons_in_source,
    count(DISTINCT person_id) FILTER (WHERE value IS NOT NULL) AS persons_with_value,
    round(100.0 * count(DISTINCT person_id) FILTER (WHERE value IS NOT NULL)
          / (SELECT count(*) FROM people.person), 1) AS pct_of_all_persons
FROM marts.q5_field_values
GROUP BY source, field;

-- Agreement: for people with a value from both sources, how often the values are equal.
-- Each source is represented by its latest record with a value for that field.
-- used_in_matching marks pairs that agree partly by construction: email (vendor-CRM) and
-- LinkedIn (vendor-scraped) are match keys; company and city are part of rule 3 (CRM-scraped).
CREATE TABLE marts.q5_field_agreement AS
WITH latest AS (
    SELECT DISTINCT ON (person_id, source, field)
        person_id, source, field, value_key
    FROM marts.q5_field_values
    WHERE value IS NOT NULL
    ORDER BY person_id, source, field, updated_at DESC NULLS LAST, record_id COLLATE "C"
)
SELECT
    a.field,
    a.source AS source_a,
    b.source AS source_b,
    count(*) AS persons_both,
    count(*) FILTER (WHERE a.value_key = b.value_key) AS persons_agree,
    round(100.0 * count(*) FILTER (WHERE a.value_key = b.value_key) / count(*), 1) AS agreement_pct,
    (a.field, a.source, b.source) IN (('email', 'crm', 'vendor'), ('linkedin', 'scraped', 'vendor'),
                                      ('company', 'crm', 'scraped'), ('city', 'crm', 'scraped')) AS used_in_matching
FROM latest a
JOIN latest b
  ON b.person_id = a.person_id
 AND b.field = a.field
 AND a.source < b.source
GROUP BY a.field, a.source, b.source;

-- Freshness: age of each source's records at the end of data.
CREATE TABLE marts.q5_source_freshness AS
SELECT
    source,
    count(*) AS records,
    count(updated_at) AS records_with_date,
    min(updated_at)::date AS oldest,
    max(updated_at)::date AS newest,
    round((percentile_cont(0.5) WITHIN GROUP (ORDER BY extract(epoch FROM timestamptz '2026-12-01 00:00:00+00' - updated_at)) / 86400)::numeric, 0) AS median_age_days,
    round((percentile_cont(0.9) WITHIN GROUP (ORDER BY extract(epoch FROM timestamptz '2026-12-01 00:00:00+00' - updated_at)) / 86400)::numeric, 0) AS p90_age_days
FROM people.source_record
GROUP BY source;

-- Scorecard per field and source: coverage, agreement with the other sources (match-key
-- pairs left out), freshness, the recommended source, and what the golden record uses.
-- Recommendation from the evidence only (decision 52), never from the golden record:
--   1. Candidates: sources with a value for the field whose agreement with the other
--      sources is at least 90%. A source with no independent agreement figure (no other
--      source has the field, or the only comparison is a matching key) stays a candidate,
--      judged on coverage alone.
--   2. Recommended: the candidate with the highest coverage of all people; ties go to the
--      fresher source (lower median age).
--   3. If no source is a candidate (every one agrees less than 90%), the freshest source
--      with a value is recommended: the values disagree, so the newest is most likely right.
-- golden_record_source: the source people.person takes the field from most often (decision 40).
-- matches_recommendation: whether that source is the recommended one.
CREATE TABLE marts.q5_field_scorecard AS
WITH agreement AS (
    SELECT field, source, sum(persons_agree) AS agree, sum(persons_both) AS both_
    FROM (
        SELECT field, source_a AS source, persons_agree, persons_both FROM marts.q5_field_agreement WHERE NOT used_in_matching
        UNION ALL
        SELECT field, source_b, persons_agree, persons_both FROM marts.q5_field_agreement WHERE NOT used_in_matching
    ) x
    GROUP BY field, source
),
golden AS (
    -- Source of each golden-record value. people.person has no linkedin source column;
    -- the slug comes from vendor when the person has a vendor slug, else scraped (decision 40).
    SELECT field, source, count(*) AS persons
    FROM (
        SELECT 'email' AS field, email_source AS source FROM people.person WHERE primary_email IS NOT NULL
        UNION ALL SELECT 'phone', phone_source FROM people.person WHERE phone IS NOT NULL
        UNION ALL SELECT 'title', title_source FROM people.person WHERE title IS NOT NULL
        UNION ALL SELECT 'company', company_source FROM people.person WHERE company IS NOT NULL
        UNION ALL SELECT 'city', city_source FROM people.person WHERE city IS NOT NULL
        UNION ALL
        SELECT 'linkedin',
               CASE WHEN EXISTS (SELECT 1 FROM people.source_record r
                                 WHERE r.person_id = p.person_id AND r.source = 'vendor'
                                   AND r.linkedin_slug IS NOT NULL)
                    THEN 'vendor' ELSE 'scraped' END
        FROM people.person p
        WHERE p.linkedin_slug IS NOT NULL
    ) g
    GROUP BY field, source
),
golden_share AS (
    SELECT field, source,
           round(100.0 * persons / sum(persons) OVER (PARTITION BY field), 1) AS golden_share_pct
    FROM golden
),
golden_top AS (
    SELECT DISTINCT ON (field) field, source AS golden_record_source
    FROM golden
    ORDER BY field, persons DESC, source
),
evidence AS (
    SELECT
        c.field,
        c.source,
        c.persons_with_value,
        c.pct_of_all_persons,
        c.record_coverage_pct,
        CASE WHEN a.both_ > 0 THEN round(100.0 * a.agree / a.both_, 1) END AS agreement_with_others_pct,
        a.both_ AS agreement_persons_compared,
        f.median_age_days
    FROM marts.q5_field_coverage c
    JOIN marts.q5_source_freshness f ON f.source = c.source
    LEFT JOIN agreement a ON a.field = c.field AND a.source = c.source
),
candidates AS (
    SELECT
        e.*,
        e.persons_with_value > 0
          AND (e.agreement_with_others_pct IS NULL OR e.agreement_with_others_pct >= 90) AS is_candidate
    FROM evidence e
),
flagged AS (
    SELECT c.*, bool_or(c.is_candidate) OVER (PARTITION BY c.field) AS field_has_candidate
    FROM candidates c
),
ranked AS (
    SELECT
        f.*,
        -- Rule 2 among candidates; rule 3 (freshest with a value) when there are none.
        row_number() OVER (
            PARTITION BY f.field
            ORDER BY f.is_candidate DESC, (f.persons_with_value > 0) DESC,
                     CASE WHEN f.field_has_candidate THEN -f.pct_of_all_persons ELSE f.median_age_days END,
                     f.median_age_days, f.source
        ) AS pick
    FROM flagged f
),
recommendation AS (
    SELECT
        field,
        source AS recommended_source,
        CASE
            WHEN NOT field_has_candidate THEN 'freshest: no source agrees at least 90%'
            WHEN agreement_with_others_pct IS NULL THEN 'coverage only: no independent agreement check'
            ELSE 'coverage, among sources agreeing at least 90%'
        END AS recommendation_basis
    FROM ranked
    WHERE pick = 1
)
SELECT
    r.field,
    r.source,
    r.persons_with_value,
    r.pct_of_all_persons,
    r.record_coverage_pct,
    r.agreement_with_others_pct,
    r.agreement_persons_compared,
    r.median_age_days,
    r.is_candidate,
    r.source = rec.recommended_source AS recommended,
    rec.recommended_source,
    rec.recommendation_basis,
    coalesce(g.golden_share_pct, 0) AS golden_share_pct,
    gt.golden_record_source,
    gt.golden_record_source = rec.recommended_source AS matches_recommendation
FROM ranked r
JOIN recommendation rec ON rec.field = r.field
LEFT JOIN golden_share g ON g.field = r.field AND g.source = r.source
LEFT JOIN golden_top gt ON gt.field = r.field;
