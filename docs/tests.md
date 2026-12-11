# Tests

Every test is a SQL query in `sql/tests/<layer>/` that returns the rows that break a rule.
Zero rows means the test passed. Any rows fail the build: the step's transaction is rolled
back, the previous version of the schema stays in place, and the failing rows are printed.

Tests run at the end of their step, inside the same transaction: 13 in staging, 5 in
people and 9 in marts. Problem numbers (#N) refer to [data_problems.md](data_problems.md),
and decisions to [decisions.md](decisions.md).

## Staging (13)

| Test | What it checks | Related |
|---|---|---|
| `test_channel_mapped` | Every signup has a first and last channel, and every channel is a known one. | #24, #27 |
| `test_city_canonical` | Every real location maps to a canonical city, and every city is canonical. | #41 |
| `test_expected_counts` | Counts found in profiling come out the same in staging; if one changes, either a fix is wrong or the raw data changed. | [data_problems.md](data_problems.md) |
| `test_free_repeats_no_calls` | A run is a free repeat exactly when it made no provider calls (1,288 runs). | DATA.md |
| `test_linkedin_slug_format` | Every LinkedIn slug has the normalised form `linkedin.com/in/<lower-case slug>`, so vendor and scraped profiles compare equal. | #32, #33 |
| `test_links` | Every child row links to an existing parent. | |
| `test_no_placeholders` | No cleaned text column holds `''` or a placeholder (`_raw` columns are not checked). | #37, #40 |
| `test_primary_keys` | Every staging and reference table has a unique, non-null primary key. | |
| `test_provider_calls_count` | `stg_provider_calls` has exactly the raw rows minus the 2,159 exact duplicates, and one row per call ID. | #18 |
| `test_required_not_null` | Values that must always be present after cleaning are not NULL, so no value failed to parse or map silently. | |
| `test_row_counts` | No rows are silently lost or duplicated: every staging table has as many rows as its raw source, with two documented exceptions. | #18, #31 |
| `test_status_canonical` | Every run status is one of the canonical values. | #7, #8, #9 |
| `test_title_canonical` | Every real title maps to a canonical title, and every title is canonical. | #42 |

## People (5)

| Test | What it checks | Related |
|---|---|---|
| `test_map_complete` | Every source record appears exactly once in `people.person_source_map`, with a `person_id`, and the counts are 2,165 vendor + 1,259 CRM + 1,542 scraped = 4,966. | |
| `test_one_linkedin_per_person` | No person holds two different LinkedIn slugs, which would mean two people were merged. | |
| `test_one_name_per_person` | No person has two different names once accents and case are ignored. A mismatch is a wrong merge to investigate. | |
| `test_person_has_records` | Every person has at least one source record, every mapped `person_id` exists in `people.person`, and `n_records` matches the map. | |
| `test_person_id_unique` | `person_id` is unique and never NULL in `people.person`. | |

## Marts (9)

| Test | What it checks | Related |
|---|---|---|
| `test_internal_not_paid` | Internal workspaces are never paying customers: every one of their plan periods has `mrr_usd = 0` and `is_paid = false`. | #3 |
| `test_mrr_bridge` | The MRR bridge holds: start + movements = end every month, each month starts where the previous one ended, and q4 and q7 agree on month-end MRR. | |
| `test_mrr_not_negative` | MRR is never negative, in any table that holds it. | |
| `test_no_credit_revenue_when_free` | Credit revenue is 0 on the free plan, for BYOK workspaces and for internal workspaces. | #3 |
| `test_plan_periods_cover` | Each workspace's plan periods run without gaps or overlaps from its start (`first_seen_at` or an earlier subscription start), and every run falls in a period. | #4, #43 |
| `test_quota_calls_match_staging` | Quota calls per provider and month in `q2_quota_monthly` equal a direct count from staging of managed HTTP-200 calls, one per call ID. | #18 |
| `test_sub_revenue_reconciles` | Subscription revenue per workspace for Sep–Nov reconciles with invoices: every billing month is invoiced once, as paid, failed or refunded. | #29 |
| `test_totals` | Totals match their source: Q5 people sum to `people.person` (2,981), Q4 and Q6 signups to the customer workspaces, and Q2 top-workspace groups to every quota call. | #3, decision 42 |
| `test_unique_keys` | Every marts table has one row per key, and no key is NULL. | |
