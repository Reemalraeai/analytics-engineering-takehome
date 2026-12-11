-- staging.stg_vendor_people: one row per vendor record. Normalised, NOT matched.
-- Fixes: #32 (LinkedIn URL variants), #41 (city spellings), #42 (title abbreviations).
-- #30 (same person under several ids): all records are kept; they are merged in the
-- people step. #31 (several emails): see stg_vendor_people_emails.

CREATE TABLE staging.stg_vendor_people AS
SELECT
    v.payload->>'id' AS vendor_person_id,
    nullif(btrim(v.payload->>'full_name'), '') AS full_name,
    v.payload->'job'->>'title' AS job_title_raw,
    -- #42: canonical title via map_title (decision 30).
    t.title,
    nullif(btrim(v.payload->'job'->>'company'), '') AS company,
    v.payload->>'location' AS location_raw,
    -- #41: canonical city via map_city.
    c.city,
    v.payload->>'linkedin_url' AS linkedin_url_raw,
    -- #32: drop scheme, 'www.', query string and trailing '/', lower-case the slug.
    'linkedin.com/in/' || regexp_replace(
        regexp_replace(lower(btrim(v.payload->>'linkedin_url')), '^(https?://)?(www\.)?linkedin\.com/in/', ''),
        '[/?].*$', '') AS linkedin_slug,
    (v.payload->>'updated_at')::timestamptz AS updated_at,
    jsonb_array_length(v.payload->'emails') AS email_count,
    v._source_file,
    v._line_no
FROM raw.vendor_people v
LEFT JOIN staging.map_title t
       ON t.variant = btrim(v.payload->'job'->>'title')
LEFT JOIN staging.map_city c
       ON c.variant = lower(btrim(regexp_replace(v.payload->>'location', ' Area$', '')));
