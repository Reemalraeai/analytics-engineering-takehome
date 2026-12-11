-- All people records from the three sources in one shape: one row per source record.
-- merge_people.py uses these rows as the nodes of the union-find, for the rule-3
-- key, and (with person_id and name_key added) as people.source_record.

SELECT
    'vendor' AS source,
    v.vendor_person_id AS record_id,
    v.full_name,
    -- Work email first: the vendor lists the work email at position 1 and a
    -- personal @gmail.example address after it (#31).
    (SELECT e.email FROM staging.stg_vendor_people_emails e
      WHERE e.vendor_person_id = v.vendor_person_id AND NOT e.is_personal
      ORDER BY e.email_position LIMIT 1) AS email,
    (SELECT e.email FROM staging.stg_vendor_people_emails e
      WHERE e.vendor_person_id = v.vendor_person_id AND e.is_personal
      ORDER BY e.email_position LIMIT 1) AS personal_email,
    NULL::text AS phone,
    v.linkedin_slug,
    v.title,
    v.company,
    v.city,
    v.updated_at
FROM staging.stg_vendor_people v

UNION ALL

SELECT
    'crm',
    c.contact_id,
    -- full_name is built with concat_ws, so a contact with no name is '' not NULL.
    nullif(c.full_name, ''),
    c.email,
    NULL,
    c.phone,
    NULL,                 -- the CRM has no LinkedIn URL
    c.title,
    c.company,
    c.city,
    c.updated_at
FROM staging.stg_crm_contacts c

UNION ALL

SELECT
    'scraped',
    s.profile_id,
    s.name,
    NULL,                 -- scraped profiles have no email
    NULL,
    NULL,                 -- and no phone
    s.linkedin_slug,
    s.title,
    s.company,
    s.city,
    s.scraped_at          -- when the profile was seen is how recent its data is
FROM staging.stg_scraped_profiles s;
