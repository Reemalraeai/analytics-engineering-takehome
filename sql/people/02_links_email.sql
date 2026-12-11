-- Rule 1 (email): two records are the same person when they share a normalised email.
-- Staging already lower-cases and trims emails in both sources (#34), so plain
-- equality is enough. Every vendor email is used, personal ones included (#31):
-- 75 CRM contacts only match a vendor record through a personal email.
-- Links vendor<->vendor (#30), vendor<->crm and crm<->crm (#35).

WITH emails AS (
    -- UNION (not UNION ALL) drops a record listing the same email twice.
    -- #31: every vendor email is a matching key, personal ones included.
    SELECT 'vendor' AS source, vendor_person_id AS record_id, email
    FROM staging.stg_vendor_people_emails
    WHERE email IS NOT NULL
    UNION
    SELECT 'crm', contact_id, email
    FROM staging.stg_crm_contacts
    WHERE email IS NOT NULL
)
SELECT
    a.source    AS source_a,
    a.record_id AS record_a,
    b.source    AS source_b,
    b.record_id AS record_b,
    -- Two records can share more than one email; one link per pair is enough.
    min(a.email) AS match_value
FROM emails a
-- #30, #35: a shared email also links vendor duplicates (vendor<->vendor) and CRM
-- duplicates (crm<->crm), so they merge into one person.
JOIN emails b
  ON a.email = b.email
 -- Each unordered pair once (and no record paired with itself).
 AND (a.source, a.record_id) < (b.source, b.record_id)
GROUP BY a.source, a.record_id, b.source, b.record_id;
