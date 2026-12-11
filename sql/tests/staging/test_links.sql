-- Test: every child row links to an existing parent.
-- Returns one row per broken link: which relationship, and the child's key.
SELECT 'stg_users -> stg_workspaces' AS link, u.user_id AS child_id
FROM staging.stg_users u
WHERE NOT EXISTS (SELECT 1 FROM staging.stg_workspaces w WHERE w.workspace_id = u.workspace_id)
UNION ALL
SELECT 'stg_workspace_plan_history -> stg_workspaces', h.workspace_id || ' ' || h.effective_from
FROM staging.stg_workspace_plan_history h
WHERE NOT EXISTS (SELECT 1 FROM staging.stg_workspaces w WHERE w.workspace_id = h.workspace_id)
UNION ALL
SELECT 'stg_workspace_plan_history -> stg_plans', h.workspace_id || ' ' || h.plan
FROM staging.stg_workspace_plan_history h
WHERE NOT EXISTS (SELECT 1 FROM staging.stg_plans p WHERE p.plan = h.plan)
UNION ALL
SELECT 'stg_workspaces.plan_current -> stg_plans', w.workspace_id
FROM staging.stg_workspaces w
WHERE NOT EXISTS (SELECT 1 FROM staging.stg_plans p WHERE p.plan = w.plan_current)
UNION ALL
SELECT 'stg_enrich_runs -> stg_workspaces', r.run_id
FROM staging.stg_enrich_runs r
WHERE NOT EXISTS (SELECT 1 FROM staging.stg_workspaces w WHERE w.workspace_id = r.workspace_id)
UNION ALL
SELECT 'stg_enrich_runs -> stg_users', r.run_id
FROM staging.stg_enrich_runs r
WHERE NOT EXISTS (SELECT 1 FROM staging.stg_users u WHERE u.user_id = r.user_id)
UNION ALL
SELECT 'stg_provider_calls -> stg_enrich_runs', c.call_id
FROM staging.stg_provider_calls c
WHERE NOT EXISTS (SELECT 1 FROM staging.stg_enrich_runs r WHERE r.run_id = c.run_id)
UNION ALL
SELECT 'stg_provider_calls -> stg_workspaces', c.call_id
FROM staging.stg_provider_calls c
WHERE NOT EXISTS (SELECT 1 FROM staging.stg_workspaces w WHERE w.workspace_id = c.workspace_id)
UNION ALL
SELECT 'stg_credit_ledger -> stg_enrich_runs', l.entry_id
FROM staging.stg_credit_ledger l
WHERE NOT EXISTS (SELECT 1 FROM staging.stg_enrich_runs r WHERE r.run_id = l.run_id)
UNION ALL
SELECT 'stg_credit_ledger -> stg_workspaces', l.entry_id
FROM staging.stg_credit_ledger l
WHERE NOT EXISTS (SELECT 1 FROM staging.stg_workspaces w WHERE w.workspace_id = l.workspace_id)
UNION ALL
SELECT 'stg_product_events -> stg_workspaces', e.event_id
FROM staging.stg_product_events e
WHERE NOT EXISTS (SELECT 1 FROM staging.stg_workspaces w WHERE w.workspace_id = e.workspace_id)
UNION ALL
SELECT 'stg_product_events -> stg_users', e.event_id
FROM staging.stg_product_events e
WHERE NOT EXISTS (SELECT 1 FROM staging.stg_users u WHERE u.user_id = e.user_id)
UNION ALL
SELECT 'stg_subscriptions -> stg_workspaces', s.subscription_id
FROM staging.stg_subscriptions s
WHERE NOT EXISTS (SELECT 1 FROM staging.stg_workspaces w WHERE w.workspace_id = s.workspace_id)
UNION ALL
SELECT 'stg_subscriptions -> stg_plans', s.subscription_id
FROM staging.stg_subscriptions s
WHERE NOT EXISTS (SELECT 1 FROM staging.stg_plans p WHERE p.plan = s.plan)
UNION ALL
SELECT 'stg_invoices -> stg_subscriptions', i.invoice_id
FROM staging.stg_invoices i
WHERE NOT EXISTS (SELECT 1 FROM staging.stg_subscriptions s WHERE s.subscription_id = i.subscription_id)
UNION ALL
SELECT 'stg_invoices -> stg_workspaces', i.invoice_id
FROM staging.stg_invoices i
WHERE NOT EXISTS (SELECT 1 FROM staging.stg_workspaces w WHERE w.workspace_id = i.workspace_id)
UNION ALL
SELECT 'stg_signup_attribution -> stg_workspaces', a.workspace_id
FROM staging.stg_signup_attribution a
WHERE NOT EXISTS (SELECT 1 FROM staging.stg_workspaces w WHERE w.workspace_id = a.workspace_id)
UNION ALL
SELECT 'stg_vendor_people_emails -> stg_vendor_people', e.vendor_person_id
FROM staging.stg_vendor_people_emails e
WHERE NOT EXISTS (SELECT 1 FROM staging.stg_vendor_people v WHERE v.vendor_person_id = e.vendor_person_id)
UNION ALL
SELECT 'ref_internal_workspaces -> stg_workspaces', i.workspace_id
FROM staging.ref_internal_workspaces i
WHERE NOT EXISTS (SELECT 1 FROM staging.stg_workspaces w WHERE w.workspace_id = i.workspace_id);
