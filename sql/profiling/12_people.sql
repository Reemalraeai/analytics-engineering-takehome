-- Profiling: people sources raw.vendor_people, raw.crm_contacts, raw.scraped_profiles (read-only).
-- Normalisations used below are for measuring only (nothing is changed):
--   email    -> lower(btrim(email))
--   linkedin -> lower-case, drop scheme, 'www.', query string and trailing '/',
--               giving 'linkedin.com/in/<slug>'
SET TIME ZONE 'UTC';

------------------------------------------------------------------------------
-- vendor_people
------------------------------------------------------------------------------

-- [vp_dup_id] Is id unique?
SELECT count(*) - count(DISTINCT payload->>'id') AS duplicate_ids FROM raw.vendor_people;

-- [vp_dup_content] Records identical except id / updated_at (same person delivered twice).
SELECT count(*) AS duplicate_groups, coalesce(sum(n - 1), 0) AS extra_records,
       (array_agg(ids ORDER BY ids))[1:3] AS examples
FROM (
    SELECT payload - 'id' - 'updated_at' AS body, count(*) AS n,
           string_agg(payload->>'id', ',' ORDER BY payload->>'id') AS ids
    FROM raw.vendor_people
    GROUP BY 1
    HAVING count(*) > 1
) d;

-- [vp_nulls] JSON nulls / missing values per field.
SELECT count(*) FILTER (WHERE payload->'full_name' IS NULL OR payload->>'full_name' IS NULL OR payload->>'full_name' = '') AS full_name,
       count(*) FILTER (WHERE jsonb_array_length(payload->'emails') = 0) AS no_emails,
       count(*) FILTER (WHERE payload->>'linkedin_url' IS NULL) AS linkedin_url,
       count(*) FILTER (WHERE payload->>'location' IS NULL) AS location,
       count(*) FILTER (WHERE payload->'job'->>'title' IS NULL) AS job_title,
       count(*) FILTER (WHERE payload->'job'->>'company' IS NULL) AS job_company,
       count(*) FILTER (WHERE payload->>'updated_at' IS NULL) AS updated_at
FROM raw.vendor_people;

-- [vp_multi_email] People with more than one email, and the kind of the extra one.
SELECT jsonb_array_length(payload->'emails') AS n_emails, count(*) AS people,
       count(*) FILTER (WHERE payload->'emails'->>1 LIKE '%@gmail.example') AS second_is_gmail,
       (array_agg(payload->>'id' ORDER BY payload->>'id'))[1:3] AS examples
FROM raw.vendor_people
GROUP BY 1
ORDER BY 1;

-- [vp_email_format] Email case / spaces / shape (all emails in the arrays).
SELECT count(*) AS emails,
       count(*) FILTER (WHERE e <> lower(e)) AS has_uppercase,
       count(*) FILTER (WHERE e <> btrim(e)) AS has_spaces,
       count(*) FILTER (WHERE e !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$') AS not_email_shaped
FROM raw.vendor_people, jsonb_array_elements_text(payload->'emails') e;

-- [vp_linkedin_variants] LinkedIn URL forms.
SELECT count(*) FILTER (WHERE u IS NULL) AS missing,
       count(*) FILTER (WHERE u ~ '^https://') AS https,
       count(*) FILTER (WHERE u ~ '^http://') AS http,
       count(*) FILTER (WHERE u !~ '^https?://') AS no_scheme,
       count(*) FILTER (WHERE u ~ '://www\.') AS www,
       count(*) FILTER (WHERE u ~ '\?') AS query_string,
       count(*) FILTER (WHERE u ~ '/$') AS trailing_slash,
       count(*) FILTER (WHERE u ~ '[A-Z]') AS uppercase,
       count(*) FILTER (WHERE u IS NOT NULL AND u <> 'https://www.linkedin.com/in/' || norm) AS not_canonical,
       (array_agg(payload->>'id' ORDER BY payload->>'id') FILTER (WHERE u ~ '[A-Z]'))[1:3] AS uppercase_examples
FROM raw.vendor_people,
     LATERAL (SELECT payload->>'linkedin_url' AS u) a,
     LATERAL (SELECT regexp_replace(regexp_replace(lower(u), '^(https?://)?(www\.)?linkedin\.com/in/', ''), '[/?].*$', '') AS norm) b;

-- [vp_dup_people] Vendor records sharing a normalised email or LinkedIn slug with another
-- vendor record (same person under several ids; includes the exact copies above).
WITH keys AS (
    SELECT DISTINCT payload->>'id' AS id, 'email:' || lower(btrim(e)) AS k
    FROM raw.vendor_people, jsonb_array_elements_text(payload->'emails') e
    UNION
    SELECT payload->>'id',
           'li:' || regexp_replace(regexp_replace(lower(payload->>'linkedin_url'), '^(https?://)?(www\.)?linkedin\.com/in/', ''), '[/?].*$', '')
    FROM raw.vendor_people WHERE payload->>'linkedin_url' IS NOT NULL
),
shared AS (SELECT k FROM keys GROUP BY k HAVING count(DISTINCT id) > 1)
SELECT count(DISTINCT id) AS records_involved,
       (array_agg(DISTINCT id))[1:3] AS examples
FROM keys JOIN shared USING (k);

-- [vp_name_format] Name casing / spacing.
SELECT count(*) FILTER (WHERE n <> btrim(n) OR n ~ '\s{2,}') AS bad_spacing,
       count(*) FILTER (WHERE n = upper(n) OR n = lower(n)) AS all_one_case,
       count(*) FILTER (WHERE n ~ '[^A-Za-z .''-]') AS non_ascii_or_symbols
FROM raw.vendor_people, LATERAL (SELECT payload->>'full_name' AS n) x;

-- [vp_location_values] Location spellings.
SELECT payload->>'location' AS location, count(*) AS n
FROM raw.vendor_people
GROUP BY 1
ORDER BY 1 NULLS FIRST;

-- [vp_title_values] Job titles.
SELECT payload->'job'->>'title' AS title, count(*) AS n
FROM raw.vendor_people
GROUP BY 1
ORDER BY 1;

-- [vp_title_variants] Records using an abbreviated / alternative title.
SELECT count(*) AS n, (array_agg(payload->>'id' ORDER BY payload->>'id'))[1:3] AS examples
FROM raw.vendor_people
WHERE payload->'job'->>'title' IN ('Mktg Manager', 'PM', 'EM', 'SWE', 'AE', 'Data Eng.', 'Software Developer');

-- [vp_location_variants] Records whose location is a variant spelling of another
-- (case, country suffix, local name).
SELECT count(*) AS n, (array_agg(payload->>'id' ORDER BY payload->>'id'))[1:3] AS examples
FROM raw.vendor_people
WHERE payload->>'location' IN ('London, UK', 'Berlin, Germany', 'Dubai, UAE', 'dubai', 'Bangalore', 'München');

-- [sp_title_in_headline] Scraped headlines using an abbreviated title (same list as vendor / CRM).
SELECT count(*) AS n, (array_agg(id ORDER BY id))[1:3] AS examples
FROM raw.scraped_profiles
WHERE split_part(split_part(split_part(headline, ' at ', 1), ' @ ', 1), ' | ', 1)
      IN ('Mktg Manager', 'PM', 'EM', 'SWE', 'AE', 'Data Eng.', 'Software Developer');

-- [vp_updated_at] updated_at format.
SELECT regexp_replace(payload->>'updated_at', '[0-9]', '9', 'g') AS shape, count(*) AS n
FROM raw.vendor_people
GROUP BY 1;

------------------------------------------------------------------------------
-- crm_contacts
------------------------------------------------------------------------------

-- [crm_dup_id] Is id unique?
SELECT count(*) - count(DISTINCT id) AS duplicate_ids FROM raw.crm_contacts;

-- [crm_blanks] '' and placeholder values ('-', 'n/a', 'N/A', 'null') per column.
SELECT col,
       count(*) FILTER (WHERE v = '') AS blank,
       count(*) FILTER (WHERE lower(v) IN ('-', 'n/a', 'null', 'none', 'na')) AS placeholder
FROM raw.crm_contacts,
     LATERAL (VALUES ('first_name', first_name), ('last_name', last_name), ('email', email),
                     ('phone', phone), ('company', company), ('title', title), ('city', city)) t(col, v)
GROUP BY col
ORDER BY col;

-- [crm_phone_placeholders] Phone values that are not a number (placeholders + blank).
SELECT phone, count(*) AS n, (array_agg(id ORDER BY id))[1:3] AS examples
FROM raw.crm_contacts
WHERE phone !~ '[0-9]'
GROUP BY phone
ORDER BY n DESC;

-- [crm_phone_formats] Phone shapes, and digit counts (10 digits = no country code).
SELECT regexp_replace(phone, '[0-9]', '9', 'g') AS shape,
       length(regexp_replace(phone, '[^0-9]', '', 'g')) AS digits,
       count(*) AS n
FROM raw.crm_contacts
WHERE phone ~ '[0-9]'
GROUP BY 1, 2
ORDER BY n DESC;

-- [crm_phone_shared] Same phone number (digits only, country code 1 added to 10-digit numbers)
-- on several contacts, and whether those contacts are different people (different surname).
SELECT count(*) AS shared_numbers, coalesce(sum(n), 0) AS contacts_involved,
       count(*) FILTER (WHERE n_surnames > 1) AS numbers_on_different_surnames,
       (array_agg(ids ORDER BY n DESC))[1:3] AS examples
FROM (
    SELECT CASE WHEN length(d) = 10 THEN '1' || d ELSE d END AS phone_norm, count(*) AS n,
           count(DISTINCT lower(split_part(last_name, ',', 1))) AS n_surnames,
           string_agg(id, ',' ORDER BY id) AS ids
    FROM raw.crm_contacts, LATERAL (SELECT regexp_replace(phone, '[^0-9]', '', 'g') AS d) x
    WHERE d <> ''
    GROUP BY 1
    HAVING count(*) > 1
) s;

-- [crm_email_format] Email case and surrounding spaces.
SELECT count(*) FILTER (WHERE email <> lower(email)) AS has_uppercase,
       count(*) FILTER (WHERE email <> btrim(email)) AS has_spaces,
       count(*) FILTER (WHERE email <> lower(btrim(email))) AS either,
       count(*) FILTER (WHERE btrim(email) !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$') AS not_email_shaped,
       (array_agg(id ORDER BY id) FILTER (WHERE email <> lower(btrim(email))))[1:3] AS examples
FROM raw.crm_contacts;

-- [crm_dup_email] Contacts sharing a normalised email (duplicates within the CRM).
SELECT count(*) AS shared_emails, coalesce(sum(n), 0) AS contacts_involved, coalesce(sum(n - 1), 0) AS extra_contacts,
       count(*) FILTER (WHERE n_raw > 1) AS only_equal_after_normalising,
       (array_agg(ids ORDER BY ids))[1:3] AS examples
FROM (
    SELECT lower(btrim(email)) AS e, count(*) AS n, count(DISTINCT email) AS n_raw,
           string_agg(id, ',' ORDER BY id) AS ids
    FROM raw.crm_contacts
    GROUP BY 1
    HAVING count(*) > 1
) d;

-- [crm_name_blank] Blank first_name: the whole name is in last_name as 'LAST, First'.
SELECT count(*) AS blank_first_name,
       count(*) FILTER (WHERE last_name ~ '^[^,]+, [^,]+$') AS last_name_is_last_comma_first,
       count(*) FILTER (WHERE last_name ~ '^[^,]+, ' AND split_part(last_name, ',', 1) = upper(split_part(last_name, ',', 1))) AS surname_in_capitals,
       (array_agg(id || ' ' || last_name ORDER BY id))[1:3] AS examples
FROM raw.crm_contacts
WHERE first_name = '';

-- [crm_name_comma_any] Any 'LAST, First' last_name where first_name is NOT blank?
SELECT count(*) AS n
FROM raw.crm_contacts
WHERE first_name <> '' AND last_name LIKE '%,%';

-- [crm_title_values] Title spellings (abbreviations vs full names, placeholders).
SELECT title, count(*) AS n FROM raw.crm_contacts GROUP BY 1 ORDER BY 1;

-- [crm_title_variants] Rows using an abbreviated / alternative title.
SELECT count(*) AS n, (array_agg(id ORDER BY id))[1:3] AS examples
FROM raw.crm_contacts
WHERE title IN ('Mktg Manager', 'PM', 'EM', 'SWE', 'AE', 'Data Eng.', 'Software Developer');

-- [crm_company_placeholder] Company written as a placeholder or blank.
SELECT count(*) AS n, (array_agg(id ORDER BY id))[1:3] AS examples
FROM raw.crm_contacts
WHERE company = '' OR lower(company) IN ('-', 'n/a', 'null');

-- [crm_city_values] City spellings.
SELECT city, count(*) AS n FROM raw.crm_contacts GROUP BY 1 ORDER BY 1;

-- [crm_city_variants] Cities that are a variant of another (case, country suffix, local name)
-- or a placeholder.
SELECT count(*) FILTER (WHERE city IN ('London, UK', 'Berlin, Germany', 'Dubai, UAE', 'dubai', 'Bangalore', 'München')) AS variant_spelling,
       count(*) FILTER (WHERE city = '' OR lower(city) IN ('-', 'n/a', 'null')) AS blank_or_placeholder,
       (array_agg(id ORDER BY id) FILTER (WHERE city IN ('London, UK', 'Berlin, Germany', 'Dubai, UAE', 'dubai', 'Bangalore', 'München')))[1:3] AS examples
FROM raw.crm_contacts;

-- [crm_dates] created_at <= updated_at? formats.
SELECT count(*) FILTER (WHERE updated_at::timestamptz < created_at::timestamptz) AS updated_before_created,
       min(created_at::timestamptz), max(updated_at::timestamptz)
FROM raw.crm_contacts;

------------------------------------------------------------------------------
-- scraped_profiles
------------------------------------------------------------------------------

-- [sp_dup_id] Is id unique?
SELECT count(*) - count(DISTINCT id) AS duplicate_ids FROM raw.scraped_profiles;

-- [sp_blanks] Empty strings per column.
SELECT count(*) FILTER (WHERE name = '') AS name, count(*) FILTER (WHERE headline = '') AS headline,
       count(*) FILTER (WHERE location = '') AS location, count(*) FILTER (WHERE profile_url = '') AS profile_url,
       count(*) FILTER (WHERE scraped_at = '') AS scraped_at
FROM raw.scraped_profiles;

-- [sp_linkedin_variants] profile_url forms.
SELECT count(*) FILTER (WHERE u ~ '^https://') AS https,
       count(*) FILTER (WHERE u ~ '^http://') AS http,
       count(*) FILTER (WHERE u !~ '^https?://') AS no_scheme,
       count(*) FILTER (WHERE u ~ '://www\.') AS www,
       count(*) FILTER (WHERE u ~ '\?') AS query_string,
       count(*) FILTER (WHERE u ~ '/$') AS trailing_slash,
       count(*) FILTER (WHERE split_part(u, '?', 1) ~ '[A-Z]') AS uppercase_in_path,
       count(*) FILTER (WHERE u <> 'https://www.linkedin.com/in/' || norm) AS not_canonical,
       count(*) FILTER (WHERE u ~ '^https://linkedin') AS no_www,
       (array_agg(id ORDER BY id) FILTER (WHERE u ~ '\?'))[1:3] AS query_examples
FROM raw.scraped_profiles,
     LATERAL (SELECT profile_url AS u) a,
     LATERAL (SELECT regexp_replace(regexp_replace(lower(u), '^(https?://)?(www\.)?linkedin\.com/in/', ''), '[/?].*$', '') AS norm) b;

-- [sp_dup_url] Profiles sharing a normalised LinkedIn URL (same person scraped twice).
SELECT count(*) AS shared_urls, coalesce(sum(n), 0) AS profiles_involved, coalesce(sum(n - 1), 0) AS extra_profiles,
       (array_agg(ids ORDER BY ids))[1:3] AS examples
FROM (
    SELECT regexp_replace(regexp_replace(lower(profile_url), '^(https?://)?(www\.)?linkedin\.com/in/', ''), '[/?].*$', '') AS norm,
           count(*) AS n, string_agg(id, ',' ORDER BY id) AS ids
    FROM raw.scraped_profiles
    GROUP BY 1
    HAVING count(*) > 1
) d;

-- [sp_location_values] Location spellings (including ' Area' suffix).
SELECT location, count(*) AS n FROM raw.scraped_profiles GROUP BY 1 ORDER BY 1;

-- [sp_location_variants] Locations with ' Area' suffix or a variant spelling.
SELECT count(*) FILTER (WHERE location LIKE '% Area') AS area_suffix,
       count(*) FILTER (WHERE regexp_replace(location, ' Area$', '') IN ('London, UK', 'Berlin, Germany', 'Dubai, UAE', 'dubai', 'Bangalore', 'München')) AS variant_spelling,
       count(*) FILTER (WHERE location LIKE '% Area'
                           OR regexp_replace(location, ' Area$', '') IN ('London, UK', 'Berlin, Germany', 'Dubai, UAE', 'dubai', 'Bangalore', 'München')) AS either,
       (array_agg(id ORDER BY id) FILTER (WHERE location LIKE '% Area'))[1:3] AS examples
FROM raw.scraped_profiles;

-- [sp_name_format] Name casing / spacing / single-word names.
SELECT count(*) FILTER (WHERE name <> btrim(name) OR name ~ '\s{2,}') AS bad_spacing,
       count(*) FILTER (WHERE name = upper(name) OR name = lower(name)) AS all_one_case,
       count(*) FILTER (WHERE name !~ ' ') AS single_word
FROM raw.scraped_profiles;

-- [sp_headline_forms] Headline shapes ('<title> at <company>', '<title> @ <company>', title only).
SELECT CASE WHEN headline ~ ' at ' THEN 'title at company'
            WHEN headline ~ ' @ ' THEN 'title @ company'
            WHEN headline ~ ' \| ' THEN 'title | company'
            ELSE 'title only' END AS form,
       count(*) AS n, (array_agg(headline ORDER BY id))[1:3] AS examples
FROM raw.scraped_profiles
GROUP BY 1
ORDER BY n DESC;

------------------------------------------------------------------------------
-- Name variants and overlap (measuring only, no merging)
------------------------------------------------------------------------------

-- [ppl_name_accents] Names written both with and without accents across sources
-- (e.g. 'Müller' / 'Muller', 'José' / 'Jose').
WITH names AS (
    SELECT 'vendor' AS source, payload->>'full_name' AS name FROM raw.vendor_people
    UNION ALL SELECT 'crm', btrim(first_name || ' ' || last_name) FROM raw.crm_contacts
    UNION ALL SELECT 'scraped', name FROM raw.scraped_profiles
)
SELECT source,
       count(*) FILTER (WHERE name ~ '[À-ÿ]') AS names_with_accents,
       count(DISTINCT name) FILTER (WHERE name ~ '[À-ÿ]') AS distinct_accented
FROM names
GROUP BY source;

-- [ppl_email_overlap] Records sharing a normalised email, within and across sources
-- (scraped_profiles has no email). Vendor: every email in the array counts.
WITH emails AS (
    SELECT DISTINCT 'vendor' AS source, payload->>'id' AS record_id, lower(btrim(e)) AS email
    FROM raw.vendor_people, jsonb_array_elements_text(payload->'emails') e
    UNION ALL
    SELECT 'crm', id, lower(btrim(email)) FROM raw.crm_contacts WHERE btrim(email) <> ''
),
per_email AS (
    SELECT email, count(DISTINCT (source, record_id)) AS records,
           count(DISTINCT record_id) FILTER (WHERE source = 'vendor') AS vendor_records,
           count(DISTINCT record_id) FILTER (WHERE source = 'crm') AS crm_records
    FROM emails GROUP BY email
)
SELECT count(*) AS distinct_emails,
       count(*) FILTER (WHERE vendor_records > 1) AS emails_on_2plus_vendor_records,
       count(*) FILTER (WHERE crm_records > 1) AS emails_on_2plus_crm_records,
       count(*) FILTER (WHERE vendor_records > 0 AND crm_records > 0) AS emails_in_vendor_and_crm
FROM per_email;

-- [ppl_email_overlap_records] Same, counted in records: how many CRM contacts share an email
-- with some vendor record, and vice versa.
WITH v AS (
    SELECT DISTINCT payload->>'id' AS record_id, lower(btrim(e)) AS email
    FROM raw.vendor_people, jsonb_array_elements_text(payload->'emails') e
),
c AS (SELECT id AS record_id, lower(btrim(email)) AS email FROM raw.crm_contacts)
SELECT (SELECT count(DISTINCT c.record_id) FROM c JOIN v USING (email)) AS crm_contacts_matching_vendor,
       (SELECT count(DISTINCT v.record_id) FROM v JOIN c USING (email)) AS vendor_records_matching_crm,
       (SELECT count(DISTINCT c.record_id) FROM c JOIN v USING (email)
         WHERE v.email LIKE '%@gmail.example') AS crm_matching_via_personal_email,
       (SELECT count(*) FROM raw.crm_contacts) AS crm_total,
       (SELECT count(*) FROM raw.vendor_people) AS vendor_total;

-- [ppl_linkedin_overlap] Records sharing a normalised LinkedIn URL, within and across sources
-- (crm_contacts has no LinkedIn URL).
WITH urls AS (
    SELECT 'vendor' AS source, payload->>'id' AS record_id,
           regexp_replace(regexp_replace(lower(payload->>'linkedin_url'), '^(https?://)?(www\.)?linkedin\.com/in/', ''), '[/?].*$', '') AS slug
    FROM raw.vendor_people WHERE payload->>'linkedin_url' IS NOT NULL
    UNION ALL
    SELECT 'scraped', id,
           regexp_replace(regexp_replace(lower(profile_url), '^(https?://)?(www\.)?linkedin\.com/in/', ''), '[/?].*$', '')
    FROM raw.scraped_profiles
),
per_slug AS (
    SELECT slug,
           count(*) FILTER (WHERE source = 'vendor') AS vendor_records,
           count(*) FILTER (WHERE source = 'scraped') AS scraped_records
    FROM urls GROUP BY slug
)
SELECT count(*) AS distinct_slugs,
       count(*) FILTER (WHERE vendor_records > 1) AS slugs_on_2plus_vendor_records,
       count(*) FILTER (WHERE scraped_records > 1) AS slugs_on_2plus_scraped_records,
       count(*) FILTER (WHERE vendor_records > 0 AND scraped_records > 0) AS slugs_in_vendor_and_scraped,
       sum(vendor_records) FILTER (WHERE vendor_records > 0 AND scraped_records > 0) AS vendor_records_matching_scraped,
       sum(scraped_records) FILTER (WHERE vendor_records > 0 AND scraped_records > 0) AS scraped_records_matching_vendor
FROM per_slug;

-- [ppl_linkedin_raw_vs_norm] How many vendor<->scraped LinkedIn matches exist only after normalising.
WITH v AS (SELECT payload->>'linkedin_url' AS u FROM raw.vendor_people WHERE payload->>'linkedin_url' IS NOT NULL),
     s AS (SELECT profile_url AS u FROM raw.scraped_profiles),
     n AS (SELECT u, regexp_replace(regexp_replace(lower(u), '^(https?://)?(www\.)?linkedin\.com/in/', ''), '[/?].*$', '') AS slug FROM v)
SELECT (SELECT count(*) FROM v JOIN s USING (u)) AS exact_raw_matches,
       (SELECT count(*) FROM n JOIN (SELECT regexp_replace(regexp_replace(lower(u), '^(https?://)?(www\.)?linkedin\.com/in/', ''), '[/?].*$', '') AS slug FROM s) s2 USING (slug)) AS normalised_matches;

-- [ppl_vendor_crm_conflicts] Vendor and CRM records sharing an email but with different
-- company or (normalised) name: shows which fields disagree between sources.
WITH v AS (
    SELECT DISTINCT payload->>'id' AS vid, lower(btrim(e)) AS email, payload->>'full_name' AS name,
           payload->'job'->>'company' AS company, payload->'job'->>'title' AS title, payload->>'location' AS location
    FROM raw.vendor_people, jsonb_array_elements_text(payload->'emails') e
),
c AS (
    SELECT id AS cid, lower(btrim(email)) AS email, btrim(first_name || ' ' || last_name) AS name,
           company, title, city
    FROM raw.crm_contacts
)
SELECT count(*) AS matched_pairs,
       count(*) FILTER (WHERE lower(v.name) <> lower(c.name)) AS name_differs,
       count(*) FILTER (WHERE c.company NOT IN ('', '-', 'n/a', 'N/A', 'null') AND v.company <> c.company) AS company_differs,
       count(*) FILTER (WHERE c.title NOT IN ('', '-', 'n/a', 'N/A', 'null') AND v.title <> c.title) AS title_differs_raw
FROM v JOIN c USING (email);

-- [ppl_title_pairs] What each abbreviated title means: for vendor and CRM records that share a
-- normalised email (one row per distinct vendor/CRM pair), take every pair where one side uses
-- the abbreviation and see which title the other side has. Pairs where both sides use the same
-- abbreviation, or the other side is blank / a placeholder, say nothing about the meaning and are
-- left out. An abbreviation is mapped only if one full title has > 90% of its pairs.
WITH v AS (
    SELECT DISTINCT payload->>'id' AS vid, lower(btrim(e)) AS email, payload->'job'->>'title' AS vendor_title
    FROM raw.vendor_people, jsonb_array_elements_text(payload->'emails') e
),
c AS (SELECT id AS cid, lower(btrim(email)) AS email, title AS crm_title FROM raw.crm_contacts),
pairs AS (SELECT DISTINCT vid, cid, vendor_title, crm_title FROM v JOIN c USING (email)),
sides AS (
    -- Look at each pair from both directions: abbreviation on the vendor side or on the CRM side.
    SELECT vendor_title AS abbrev, crm_title AS other FROM pairs
    UNION ALL
    SELECT crm_title, vendor_title FROM pairs
),
informative AS (
    SELECT abbrev, other
    FROM sides
    WHERE abbrev IN ('PM', 'EM', 'SWE', 'AE', 'Mktg Manager', 'Data Eng.', 'Software Developer')
      AND other <> abbrev
      AND other NOT IN ('', '-', 'n/a', 'N/A', 'null')
)
SELECT abbrev, other AS paired_with, count(*) AS pairs,
       round(100.0 * count(*) / sum(count(*)) OVER (PARTITION BY abbrev), 1) AS pct_of_informative_pairs
FROM informative
GROUP BY abbrev, other
ORDER BY abbrev, pairs DESC;
