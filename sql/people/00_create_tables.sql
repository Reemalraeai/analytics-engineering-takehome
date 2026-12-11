-- Tables that pipeline/merge_people.py fills with COPY. people.person is built
-- afterwards from these tables by 10_person.sql.
--
-- No primary keys on purpose: uniqueness and completeness are checked by
-- sql/tests/people/, which list every offending row instead of stopping at the
-- first constraint error.

-- One row per source record with the fields the golden record is built from.
-- name_key is computed in Python (accents removed, case folded) so the name test
-- and the rule-3 match use exactly the same comparison.
CREATE TABLE people.source_record (
    person_id      text,
    source         text,         -- 'vendor', 'crm' or 'scraped'
    record_id      text,
    full_name      text,
    name_key       text,
    email          text,         -- vendor: first non-personal email; crm: the contact's email
    personal_email text,         -- vendor only: first personal (@gmail.example) email
    phone          text,         -- crm only
    linkedin_slug  text,         -- vendor and scraped
    title          text,
    company        text,
    city           text,
    updated_at     timestamptz   -- vendor/crm updated_at, scraped scraped_at
);

-- The deliverable from the brief: every source record mapped to its person.
CREATE TABLE people.person_source_map (
    source    text,
    record_id text,
    person_id text
);

-- Every link used to merge records, so each merge can be explained.
-- (source_a, record_a) is always the smaller of the two records.
CREATE TABLE people.match_links (
    source_a    text,
    record_a    text,
    source_b    text,
    record_b    text,
    rule        text,            -- 'email', 'linkedin' or 'name_company_city'
    match_value text             -- the shared email, slug, or 'name | company | city' key
);

-- Rule-3 (name + company + city) candidate pairs that were NOT merged, and why.
CREATE TABLE people.match_skipped (
    source_a  text,              -- always 'crm'
    record_a  text,
    source_b  text,              -- always 'scraped'
    record_b  text,
    match_key text,
    reason    text               -- 'ambiguous' or 'linkedin_conflict'
);
