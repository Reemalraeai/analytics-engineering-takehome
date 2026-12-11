-- staging.stg_signup_attribution: one row per workspace signup, with its channels.
-- Fixes: #24 (utm_source spellings), #25 (medium: channel comes from the source),
--        #26 (campaign case and '-'), #27 (no UTM: referrer or direct).
-- #28: both first and last touch are kept; Q6 uses first touch (decision 29).
-- Channel rule: the UTM source if there is one, else the referrer, else 'direct'.
-- Only first_referrer exists, so last touch falls back to it too (every row with no
-- last-touch UTM also has no first-touch UTM).

CREATE TABLE staging.stg_signup_attribution AS
SELECT
    s.workspace_id,
    s.signup_at::timestamptz AS signup_at,
    s.landing_page,

    -- First touch. Source and medium kept as delivered (blank -> NULL).
    nullif(btrim(s.first_utm_source), '') AS first_utm_source,
    nullif(btrim(s.first_utm_medium), '') AS first_utm_medium,
    -- #26: 'TALENT_LEADERS_ABM' and 'talent-leaders-abm' -> 'talent_leaders_abm'.
    nullif(replace(lower(btrim(s.first_utm_campaign)), '-', '_'), '') AS first_utm_campaign,
    nullif(btrim(s.first_referrer), '') AS first_referrer,
    CASE
        -- #24, #25: channel from the source via map_channel (decision 28).
        WHEN nullif(btrim(s.first_utm_source), '') IS NOT NULL THEN fu.channel
        -- #27: no UTM -> channel from the referrer.
        WHEN nullif(btrim(s.first_referrer), '') IS NOT NULL THEN fr.channel
        -- #27: no UTM and no referrer.
        ELSE 'direct'
    END AS first_channel,

    -- Last touch.
    nullif(btrim(s.last_utm_source), '') AS last_utm_source,
    nullif(btrim(s.last_utm_medium), '') AS last_utm_medium,
    nullif(replace(lower(btrim(s.last_utm_campaign)), '-', '_'), '') AS last_utm_campaign,
    CASE
        -- #24, #25: channel from the source via map_channel; medium is detail only.
        WHEN nullif(btrim(s.last_utm_source), '') IS NOT NULL THEN lu.channel
        WHEN nullif(btrim(s.first_referrer), '') IS NOT NULL THEN fr.channel
        ELSE 'direct'
    END AS last_channel,

    s._source_file,
    s._line_no
FROM raw.signup_attribution s
-- An unmapped source or referrer gives a NULL channel, which test_channel_mapped reports.
LEFT JOIN staging.map_channel fu
       ON fu.source_type = 'utm_source' AND fu.source_value = lower(btrim(s.first_utm_source))
LEFT JOIN staging.map_channel lu
       ON lu.source_type = 'utm_source' AND lu.source_value = lower(btrim(s.last_utm_source))
LEFT JOIN staging.map_channel fr
       ON fr.source_type = 'referrer' AND fr.source_value = lower(btrim(s.first_referrer));
