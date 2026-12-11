-- Totals that must match their source:
--   Q5: people by source combination sum to people.person (2,981, decision 42),
--       and their records to every source record.
--   Q4, Q6: signups sum to the customer workspaces (internal excluded, #3).
--   Q2: top-workspace groups add up to every quota call.

SELECT 'q5 persons' AS check_name,
       (SELECT sum(persons) FROM marts.q5_source_overlap) AS marts_total,
       (SELECT count(*) FROM people.person) AS expected
WHERE (SELECT sum(persons) FROM marts.q5_source_overlap) IS DISTINCT FROM (SELECT count(*) FROM people.person)
UNION ALL
SELECT 'q5 records',
       (SELECT sum(records) FROM marts.q5_source_overlap),
       (SELECT count(*) FROM people.person_source_map)
WHERE (SELECT sum(records) FROM marts.q5_source_overlap) IS DISTINCT FROM (SELECT count(*) FROM people.person_source_map)
UNION ALL
SELECT 'q4 signups',
       (SELECT sum(new_signups) FROM marts.q4_monthly_growth),
       (SELECT count(*) FROM marts.dim_workspace WHERE NOT is_internal)
WHERE (SELECT sum(new_signups) FROM marts.q4_monthly_growth)
      IS DISTINCT FROM (SELECT count(*) FROM marts.dim_workspace WHERE NOT is_internal)
UNION ALL
SELECT 'q6 signups (' || attribution || ')', sum(signups),
       (SELECT count(*) FROM marts.dim_workspace WHERE NOT is_internal)
FROM marts.q6_channel_summary
GROUP BY attribution
HAVING sum(signups) IS DISTINCT FROM (SELECT count(*) FROM marts.dim_workspace WHERE NOT is_internal)
UNION ALL
SELECT 'q2 top workspaces',
       (SELECT sum(quota_calls) FROM marts.q2_top_workspaces),
       (SELECT count(*) FROM marts.fct_quota_calls)
WHERE (SELECT sum(quota_calls) FROM marts.q2_top_workspaces) IS DISTINCT FROM (SELECT count(*) FROM marts.fct_quota_calls);
