-- staging.stg_vendor_people_emails: one row per vendor record and email.
-- Fixes: #31 (several emails per vendor person: work email plus a personal one).
-- All emails are kept so the people step can match on any of them (decision on #31).

CREATE TABLE staging.stg_vendor_people_emails AS
SELECT
    v.payload->>'id' AS vendor_person_id,
    -- Same normalisation as CRM emails (#34), so the two sources compare equal.
    lower(btrim(e.email)) AS email,
    -- Position in the vendor's array: 1 is the work email.
    e.position::int AS email_position,
    -- Personal addresses are all on the gmail.example domain in this data.
    lower(btrim(e.email)) LIKE '%@gmail.example' AS is_personal,
    v._source_file,
    v._line_no
FROM raw.vendor_people v
-- #31: one row per (vendor record, email); work and personal emails are both kept.
CROSS JOIN LATERAL jsonb_array_elements_text(v.payload->'emails') WITH ORDINALITY AS e(email, position);
