-- Test: every signup has a first and last channel, and every channel is a known one
-- (#24, #27). An unmapped utm_source or referrer shows up here as a NULL channel.
SELECT workspace_id, first_utm_source, first_referrer, first_channel, last_utm_source, last_channel
FROM staging.stg_signup_attribution
WHERE first_channel IS NULL
   OR last_channel IS NULL
   OR first_channel NOT IN (SELECT channel FROM staging.map_channel UNION SELECT 'direct')
   OR last_channel NOT IN (SELECT channel FROM staging.map_channel UNION SELECT 'direct');
