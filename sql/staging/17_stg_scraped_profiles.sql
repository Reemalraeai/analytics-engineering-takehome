-- staging.stg_scraped_profiles: one row per scraped public profile. Normalised, NOT matched.
-- Fixes: #33 (LinkedIn URL variants), #41 (city spellings and ' Area' suffix),
--        #42 (title abbreviations). Title and company are parsed from the headline.

CREATE TABLE staging.stg_scraped_profiles AS
WITH parsed AS (
    SELECT
        s.*,
        -- Headlines come as '<title> at <company>', '<title> @ <company>',
        -- '<title> | <company>' or just '<title>'.
        btrim(CASE
            WHEN s.headline LIKE '% at %' THEN split_part(s.headline, ' at ', 1)
            WHEN s.headline LIKE '% @ %'  THEN split_part(s.headline, ' @ ', 1)
            WHEN s.headline LIKE '% | %'  THEN split_part(s.headline, ' | ', 1)
            ELSE s.headline
        END) AS title_raw,
        nullif(btrim(CASE
            WHEN s.headline LIKE '% at %' THEN split_part(s.headline, ' at ', 2)
            WHEN s.headline LIKE '% @ %'  THEN split_part(s.headline, ' @ ', 2)
            WHEN s.headline LIKE '% | %'  THEN split_part(s.headline, ' | ', 2)
        END), '') AS company
    FROM raw.scraped_profiles s
)
SELECT
    p.id AS profile_id,
    nullif(btrim(p.name), '') AS name,
    p.headline,
    p.title_raw,
    -- #42: canonical title via map_title (decision 30).
    t.title,
    p.company,
    p.location AS location_raw,
    -- #41: strip ' Area', then canonical city via map_city.
    c.city,
    p.profile_url AS profile_url_raw,
    -- #33: same normalisation as vendor URLs (#32).
    'linkedin.com/in/' || regexp_replace(
        regexp_replace(lower(btrim(p.profile_url)), '^(https?://)?(www\.)?linkedin\.com/in/', ''),
        '[/?].*$', '') AS linkedin_slug,
    p.scraped_at::timestamptz AS scraped_at,
    p._source_file,
    p._line_no
FROM parsed p
LEFT JOIN staging.map_title t ON t.variant = p.title_raw
LEFT JOIN staging.map_city c
       ON c.variant = lower(btrim(regexp_replace(p.location, ' Area$', '')));
