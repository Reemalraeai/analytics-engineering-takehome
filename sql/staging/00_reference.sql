-- Reference tables used by the staging files.
-- Fixes: #3 (internal workspaces), #24 and #27 (channels), #41 (cities), #42 (titles).
-- Kept as small VALUES lists so every mapping is visible in one place and can be tested.

-- #3: internal / test workspaces (decision 19). One list, used wherever is_internal is needed.
CREATE TABLE staging.ref_internal_workspaces AS
SELECT workspace_id
FROM (VALUES
    ('ws_015'),  -- Sales Demo Workspace
    ('ws_022'),  -- zz_test_do_not_use
    ('ws_030')   -- Internal QA
) AS t(workspace_id);

-- #24, #27: marketing channel per UTM source or referrer (decision 28).
-- source_value is lower-case: lookups use lower(btrim(value)), which also covers
-- 'Google', 'LinkedIn' and 'Newsletter'. With no UTM source and no referrer the
-- channel is 'direct' (applied in stg_signup_attribution, not stored here).
CREATE TABLE staging.map_channel AS
SELECT source_type, source_value, channel
FROM (VALUES
    ('utm_source', 'fb',         'meta_ads'),
    ('utm_source', 'facebook',   'meta_ads'),
    ('utm_source', 'instagram',  'meta_ads'),
    ('utm_source', 'meta',       'meta_ads'),
    ('utm_source', 'adwords',    'google_ads'),
    ('utm_source', 'google',     'google_ads'),
    ('utm_source', 'linkedin',   'linkedin_ads'),
    ('utm_source', 'lnkd',       'linkedin_ads'),
    ('utm_source', 'newsletter', 'email'),
    ('referrer',   'google.com',           'organic_search'),
    ('referrer',   'partner-blog.example', 'referral')
) AS t(source_type, source_value, channel);

-- #41: one canonical city per spelling. variant is lower-case; lookups strip a
-- trailing ' Area' (scraped profiles) and compare lower(btrim(value)).
-- Identity rows are included so every valid value maps.
CREATE TABLE staging.map_city AS
SELECT variant, city
FROM (VALUES
    ('abu dhabi',       'Abu Dhabi'),
    ('riyadh',          'Riyadh'),
    ('dubai',           'Dubai'),
    ('dubai, uae',      'Dubai'),
    ('london',          'London'),
    ('london, uk',      'London'),
    ('berlin',          'Berlin'),
    ('berlin, germany', 'Berlin'),
    ('munich',          'Munich'),
    ('münchen',         'Munich'),
    ('bengaluru',       'Bengaluru'),
    ('bangalore',       'Bengaluru')
) AS t(variant, city);

-- #42: one canonical title per spelling (decision 30). Abbreviations are mapped
-- only where vendor/CRM pairs showed one meaning (12_people.sql > ppl_title_pairs).
-- SWE, Software Developer and Software Engineer are treated as one title.
-- Identity rows are included so every valid value maps.
CREATE TABLE staging.map_title AS
SELECT variant, title
FROM (VALUES
    ('AE',                  'Account Executive'),
    ('Account Executive',   'Account Executive'),
    ('Data Eng.',           'Data Engineer'),
    ('Data Engineer',       'Data Engineer'),
    ('EM',                  'Engineering Manager'),
    ('Engineering Manager', 'Engineering Manager'),
    ('Mktg Manager',        'Marketing Manager'),
    ('Marketing Manager',   'Marketing Manager'),
    ('PM',                  'Product Manager'),
    ('Product Manager',     'Product Manager'),
    ('SWE',                 'Software Engineer'),
    ('Software Developer',  'Software Engineer'),
    ('Software Engineer',   'Software Engineer'),
    ('Head of Sales',       'Head of Sales'),
    ('Sales Lead',          'Sales Lead'),
    ('Recruiter',           'Recruiter'),
    ('Talent Acquisition',  'Talent Acquisition')
) AS t(variant, title);
