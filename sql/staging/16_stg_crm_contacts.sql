-- staging.stg_crm_contacts: one row per CRM contact. Normalised, NOT matched.
-- Fixes: #34 (email case and spaces), #36 ('LAST, First' names), #37 (phone placeholders),
--        #38 (phone formats), #40 (company / title / city placeholders),
--        #41 (city spellings), #42 (title abbreviations).
-- #35 (duplicate contacts) and #39 (shared phone numbers) are left to the people step:
-- all contacts are kept, and phone is never used as a matching key.
-- Placeholders: '', '-', 'n/a', 'N/A', 'null' all become NULL.

CREATE TABLE staging.stg_crm_contacts AS
WITH cleaned AS (
    -- #37, #40: placeholders -> NULL, once per column, so the steps below see clean values.
    SELECT
        id,
        CASE WHEN lower(btrim(first_name)) IN ('', '-', 'n/a', 'null') THEN NULL ELSE btrim(first_name) END AS first_name,
        CASE WHEN lower(btrim(last_name))  IN ('', '-', 'n/a', 'null') THEN NULL ELSE btrim(last_name)  END AS last_name,
        CASE WHEN lower(btrim(phone))      IN ('', '-', 'n/a', 'null') THEN NULL ELSE btrim(phone)      END AS phone,
        CASE WHEN lower(btrim(company))    IN ('', '-', 'n/a', 'null') THEN NULL ELSE btrim(company)    END AS company,
        CASE WHEN lower(btrim(title))      IN ('', '-', 'n/a', 'null') THEN NULL ELSE btrim(title)      END AS title,
        CASE WHEN lower(btrim(city))       IN ('', '-', 'n/a', 'null') THEN NULL ELSE btrim(city)       END AS city,
        email, phone AS phone_raw, title AS title_raw, city AS city_raw,
        created_at, updated_at, _source_file, _line_no
    FROM raw.crm_contacts
),
named AS (
    SELECT
        cleaned.*,
        -- #36: a blank first_name always comes with 'LAST, First' in last_name.
        (first_name IS NULL AND last_name LIKE '%, %') AS name_in_last_name,
        regexp_replace(phone, '[^0-9]', '', 'g') AS phone_digits
    FROM cleaned
)
SELECT
    n.id AS contact_id,
    CASE WHEN n.name_in_last_name THEN btrim(split_part(n.last_name, ',', 2)) ELSE n.first_name END AS first_name,
    -- #36: surname is written in capitals there ('BRAUN'); title-case it ('Braun').
    CASE WHEN n.name_in_last_name THEN initcap(lower(btrim(split_part(n.last_name, ',', 1)))) ELSE n.last_name END AS last_name,
    concat_ws(' ',
        CASE WHEN n.name_in_last_name THEN btrim(split_part(n.last_name, ',', 2)) ELSE n.first_name END,
        CASE WHEN n.name_in_last_name THEN initcap(lower(btrim(split_part(n.last_name, ',', 1)))) ELSE n.last_name END
    ) AS full_name,
    -- #34: same normalisation as vendor emails.
    nullif(lower(btrim(n.email)), '') AS email,
    n.email AS email_raw,
    CASE
        -- #38: digits only, '+' and country code 1 (all numbers are North American):
        -- 10 digits have no country code, 11 digits starting with 1 already have it.
        WHEN length(n.phone_digits) = 10 THEN '+1' || n.phone_digits
        WHEN length(n.phone_digits) = 11 AND n.phone_digits LIKE '1%' THEN '+' || n.phone_digits
        -- Anything else stays NULL, which test_required_not_null reports.
    END AS phone,
    n.phone_raw,
    n.company,
    n.title_raw,
    -- #42: canonical title via map_title (decision 30).
    t.title,
    n.city_raw,
    -- #41: canonical city via map_city.
    c.city,
    n.created_at::timestamptz AS created_at,
    n.updated_at::timestamptz AS updated_at,
    n._source_file,
    n._line_no
FROM named n
LEFT JOIN staging.map_title t ON t.variant = n.title
LEFT JOIN staging.map_city c ON c.variant = lower(n.city);
