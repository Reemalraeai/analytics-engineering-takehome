# Hyreflow take-home: analytics database and answers

This repo rebuilds a Postgres analytics database from the source files in `raw/` with one command. The build loads the files as they are, finds and handles 43 documented data problems, merges three people sources into one record per person, and builds reporting tables and charts that answer the seven questions in [BRIEF.md](BRIEF.md). Every step is tested, and a failing test stops the build.

## Contents

1. [Quick start](#quick-start)
2. [How it works](#how-it-works)
3. [Answers to the 7 questions](#answers-to-the-7-questions)
4. [Recommended actions](#recommended-actions)
5. [People merge](#people-merge)
6. [Data problems](#data-problems)
7. [Key decisions](#key-decisions)
8. [How I used AI](#how-i-used-ai)
9. [Repo layout](#repo-layout)
10. [Known limitations](#known-limitations)

---

## Quick start

**Prerequisites**
- PostgreSQL running locally, with a user that can create a database.
- Python 3.13 or later (tested on 3.13 and 3.15).

**Rebuild everything**

```bash
python3 -m venv .venv
source .venv/bin/activate
pip install -r requirements.txt
python build.py
```

- **Database:** set by `DATABASE_URL`. The default is `dbname=reem_hyreflow_takehome`, and the database is created automatically if it doesn't exist. To use another one: `DATABASE_URL="postgresql://user:password@localhost:5432/mydb" python build.py`.
- **Time:** a full rebuild takes about 7 s.
- **Repeatable:** each step drops its schema and builds it again from `raw/`, so running the build again gives the same tables and the same `person_id`s. On the same machine the charts also come out identical. On a different machine they can differ slightly, because the available fonts can differ.

---

## How it works

```
raw/ files ──► raw ──► staging ──► people ──► marts ──► charts/*.png
              as-is    cleaned    one row     answers    one per
              + row    + typed    per person  to Q1–Q7   finding
              counts   + tests    + tests     + tests
```

| Step | Schema | What it does | Code |
|---|---|---|---|
| raw | `raw` | Loads all 16 source tables as they are: CSV columns as text, JSONL lines as `jsonb`. Adds `_source_file` and `_line_no` to every row. Re-counts each file on its own and compares with the table. | [pipeline/load_raw.py](pipeline/load_raw.py) |
| staging | `staging` | One cleaned, typed table per source table, plus mapping tables. Every data fix lives here or in a later step, tagged `-- #N:`. Raw values are kept beside the cleaned ones (`status_raw`, `phone_raw`, …). | [pipeline/build_staging.py](pipeline/build_staging.py), [sql/staging/](sql/staging/) |
| people | `people` | Merges vendor, CRM and scraped records into people, and builds `person_source_map` and a golden record. | [pipeline/merge_people.py](pipeline/merge_people.py), [sql/people/](sql/people/) |
| marts | `marts` | Shared facts and dimensions (`dim_workspace`, `workspace_plan_periods`, `fct_runs`, `fct_quota_calls`, `monthly_revenue`) plus one set of tables per question (`q1_*` … `q7_*`). | [pipeline/build_marts.py](pipeline/build_marts.py), [sql/marts/](sql/marts/) |
| charts | n/a | Draws every chart from the marts tables, so a chart can't disagree with the data. | [pipeline/build_charts.py](pipeline/build_charts.py) |

**One transaction per step.** If anything in a step fails, Postgres rolls the whole step back, the previous version stays in place, and the build stops. The step order is in [build.py](build.py).

**Tests.** Each test is a query that returns the rows that break a rule. An empty result means it passed. Tests run inside the step's transaction, so a failing test rolls the step back and prints the bad rows.

| Step | Tests | Examples |
|---|---|---|
| staging | 13 | Primary keys, expected counts for each known problem, no placeholders left, canonical statuses, cities and titles, every channel mapped, all links resolve |
| people | 5 | Every source record mapped once, unique `person_id`, no person with two LinkedIn slugs or two different names |
| marts | 9 | MRR bridge (start + movements = end), subscription revenue matches invoices, every run falls in exactly one plan period, no credit revenue on free plans, internal workspaces never paid |

Every test and what it checks is listed in [docs/tests.md](docs/tests.md). Profiling queries behind the data problems are in [sql/profiling/](sql/profiling/).

---

## Answers to the 7 questions

Usage data covers 1 Sep to 30 Nov 2026. Signups go back to May, and billing and ad spend to June. "Customers" excludes the three internal workspaces. Full detail, source tables and caveats for each answer are in **[docs/findings.md](docs/findings.md)**.

### 1. "Customers say enrichment is slow. Is it?"

**For most runs, no. For the slowest tenth, yes, and the delay is the queue, not the enrichment.**
- Half of customer runs finish within about 33 s.
- The slowest 10% take about 7 min (p90 421 s in November). p90 queue wait alone is 6.5 min, while p90 processing is only 39 s.
- Retries are the worst case: a run re-queued after its worker died takes 29 min at p90 on its second attempt and 58 min on its third.
- Failures rose from 9.8% of runs in September to 13.2% in November. From the week of 9 Nov, provider_c rate-limits 28% of its calls.

![Q1: weekly run timing](charts/q1_weekly_timing.png)

More charts: [outcomes](charts/q1_outcomes.png), [slowness breakdown](charts/q1_slowness_breakdown.png), [provider latency](charts/q1_provider_latency.png).

### 2. "Who is eating our provider quota, and are we going to run out?"

**One customer, and yes, on one provider.**
- ws_014 Northpoint Recruiting made 33% of all quota calls in Sep–Nov, and 44% in November.
- The three internal workspaces used 9%, more than any customer except ws_014.
- provider_e (phone) used 106% of its November quota (4,891 of 4,600 calls) and went over it on 27 Nov. At November's rate it needs 5,054 calls in December, 110% of its quota.
- Every other provider is forecast at 67% of its December quota or less.

![Q2: December quota forecast](charts/q2_quota_vs_forecast.png)

More charts: [November cumulative usage](charts/q2_nov_cumulative.png), [top workspaces](charts/q2_top_workspaces.png).

### 3. "Are we losing money on any customers?"

**Not overall, but 5 customers lose money on usage alone.**
- None of the 42 subscribed workspaces has a negative margin. In Sep–Nov they brought $37,089 of revenue against $2,805 of provider cost.
- For 5 customers, all on the scale plan (the cheapest credits), the credits they paid were below the provider cost of their calls. ws_045 Primeharbor Staffing is the clearest at −$137.
- Free-plan workspaces cost $90 in provider fees, and the internal workspaces cost $363.

![Q3: margin by customer](charts/q3_margin_by_customer.png)

More charts: [segments](charts/q3_segments.png).

### 4. "Are we growing? I need something for investors."

**Usage is growing, revenue is not: November reversed five months of MRR growth.**
- Month-end MRR grew from $2,010 in June to $13,879 in October, then fell to $9,467 in November as paying workspaces dropped from 39 to 26.
- Usage kept growing from September to November: runs went from 2,037 to 3,981, active users from 156 to 200, and active workspaces from 45 to 60.
- New signups fell from 15 a month (August and September) to 7 in November.

![Q4: growth](charts/q4_growth.png)

### 5. "How many unique people do we actually have, and which source should we trust for what?"

**2,981 unique people from 4,966 source records, and half of them (1,499) appear in more than one source.** 406 people are in all three sources, and 1,482 are in only one.

Which source to trust for each field is decided from coverage, agreement and freshness alone, then checked against the golden record:

| Field | Trust | Why |
|---|---|---|
| Email | vendor | highest coverage (71%) |
| LinkedIn | vendor | highest coverage (66%) |
| Phone | CRM | the only source |
| Title | scraped | freshest, since no source agrees 90% of the time |
| Company | vendor | highest coverage (71%) |
| City | vendor | highest coverage (63%) |

- **Phone:** only 5.5% of people have a usable phone once shared test numbers are removed.
- **City:** every source agrees 100%, so the choice of source changes no value.
- **Golden record:** its rules match the evidence for 5 of 6 fields. For city it takes the newest value, which is mostly scraped.

![Q5: source overlap](charts/q5_overlap.png)

![Q5: field scorecard](charts/q5_field_scorecard.png)

### 6. "Which channels bring us customers who actually pay, and what does each one cost us?"

**LinkedIn Ads and referrals bring payers; Meta does not.** By first touch:

| Channel | Signups → paid | Cost per paying customer | Return per $1 of spend |
|---|---|---|---|
| LinkedIn Ads | 17 → 17 (11 still paying) | $1,370 | $1.31 |
| Google Ads | 15 → 7 | $2,670 | $0.36 |
| Meta Ads | 13 → 2 (none still paying) | $4,330 | $0.51 |
| Referral | 8 → 8 ($20,668 revenue) | no ad spend | n/a |
| Organic search | 13 → 7 | no ad spend | n/a |

By last touch, Google Ads gets 30 signups and 20 payers ($935 per paying customer). So Google Ads is often the last click for workspaces that first arrived through another channel. The channels are small (2–17 signups), so one customer moves the rates a lot.

![Q6: channels](charts/q6_channels.png)

### 7. "What's our MRR, how is it moving, and where are we leaking revenue?"

**MRR is $9,467 at the end of November, down from a $13,879 peak in October.**
- **How it moved:** new subscriptions added $1,800–$2,750 a month from June to September. October's growth came mostly from 9 upgrades (+$3,150 expansion). In November, 16 cancellations removed $4,826, while new subscriptions added only $414.
- **Leakage:** reported as two kinds that are never added together.
  - **Lost revenue, $2,339:** 10 failed invoices ($2,140), of which 8 subscriptions are still active, plus 1 refunded invoice ($199).
  - **Cost or risk, $893:**
    - $452 of credits charged on failed or cancelled runs
    - $363 of internal provider cost
    - $53 of reserves never settled
    - $26 of provider cost from cancelled workspaces that still show a paid plan

![Q7: MRR bridge](charts/q7_mrr_bridge.png)

![Q7: leakage](charts/q7_leakage.png)

---

## Recommended actions

Based on the findings; the decisions sit with each team.

- **Founder (Q1):** add worker capacity, or scale workers on queue depth, and detect dead workers faster, because the slow runs are waiting in the queue and retries are the worst case. Ask provider_c to raise its rate limit.
- **Ops (Q2):** raise provider_e's December quota (forecast 5,054 calls against 4,600), and review ws_014's usage (44% of November quota calls).
- **Founder (Q3):** review credit pricing on the scale plan, starting with the 5 customers whose usage costs more than their credits bring in.
- **Founder (Q4):** find out why 16 workspaces cancelled in November before presenting to investors.
- **Data (Q5):** use the golden record (`people.person`) as the source of truth. Don't rely on CRM phones: only 5.5% of people have a usable one. Refresh the vendor data, which is the stalest source (median age 113 days).
- **Marketing (Q6):** consider moving budget from Meta Ads to LinkedIn Ads. Check Google Ads' role as the last click before signup.
- **RevOps (Q7):** follow up the 8 failed invoices on subscriptions that are still active. Confirm whether the 16 cancelled workspaces still have paid access.

---

## People merge

The brief asks for one row per unique person across the vendor, CRM and scraped sources. The merge code is [pipeline/merge_people.py](pipeline/merge_people.py) and [sql/people/](sql/people/).

**Three matching rules**

| # | Rule | Sources | Why it's safe |
|---|---|---|---|
| 1 | Same normalised email | vendor ↔ vendor, vendor ↔ CRM, CRM ↔ CRM | An email identifies one person. All vendor emails are used, personal ones included. |
| 2 | Same LinkedIn slug | vendor ↔ vendor, vendor ↔ scraped | A slug identifies one profile. URLs are normalised first; raw URLs give 0 matches. |
| 3 | Same name + company + city | CRM ↔ scraped only | CRM and scraped share no identifier. Names are compared without accents or case, and all three fields must be present. |

Records linked directly or through a chain are grouped with union-find. Name alone, title and phone are never matching keys: names repeat, titles are shared, and phone numbers are shared test numbers (#39).

**Safety checks on rule 3.** Name + company + city is weaker evidence, so it merges only when:
- the key's CRM records all belong to one group, and so do its scraped records, after rules 1 and 2. Otherwise the pair is skipped as `ambiguous`.
- the merge wouldn't put two different LinkedIn slugs into one person. Otherwise it is skipped as `linkedin_conflict`.

**Validation.** On pairs that the vendor data independently confirms, rule 3 is right 241 times out of 243.

**Results**

| | Count |
|---|---|
| Source records | 4,966 (2,165 vendor, 1,259 CRM, 1,542 scraped) |
| People after rules 1 and 2 | 3,142 |
| Rule-3 merges | 161 (from 381 CRM × scraped links; most rule-3 keys join records that rules 1–2 had already grouped) |
| Rule-3 candidates skipped | 12 (10 ambiguous, 2 LinkedIn conflicts) |
| **Unique people** | **2,981** |

**Tables in schema `people`**

| Table | Contents |
|---|---|
| `people.person_source_map` | `(source, record_id, person_id)` for every source record. `source` is `vendor`, `crm` or `scraped`. |
| `people.person` | One golden record per person, with a `<field>_source` column saying where each value came from |
| `people.source_record` | Every source record in one shape, with its `person_id` |
| `people.match_links` | Evidence: every link used to merge records, with its rule and matching value |
| `people.match_skipped` | Evidence: every rule-3 candidate that was not merged, and why |

`person_id` is `p_` plus a 5-digit number, assigned in order of each person's smallest `(source, record_id)`, so it is the same on every rebuild.

---

## Data problems

All 43 problems found in the raw data, with how they were fixed. Each fix is tagged in the SQL with its problem number (`-- #12:`, or `-- #24, #25:` when one line fixes two problems), so `grep -rn '#12' sql/` finds it. Evidence, example IDs and the profiling query for each one are in **[docs/data_problems.md](docs/data_problems.md)**.

| # | Problem | Rows affected | Fix | Where (file, tag) |
|---|---|---|---|---|
| 1 | `byok` boolean written 9 ways (`TRUE`, `1`, `yes`, …) | 23 workspaces | Lower-case; `true`/`1`/`yes` → true, `false`/`0`/`no` → false | `sql/staging/03_stg_workspaces.sql` `-- #1:` |
| 2 | `byok` blank | 5 workspaces | Set to false: only managed-key calls, and they have credit-ledger rows | `sql/staging/03_stg_workspaces.sql` `-- #2:` |
| 3 | Three internal or test workspaces | 3 workspaces (24 users, 560 runs, 16,253 calls) | `is_internal` flag; excluded from customer metrics, kept in quota and provider cost as "internal" | `sql/staging/00_reference.sql`, `03_stg_workspaces.sql` `-- #3:` |
| 4 | Cancellations never recorded in `plan` | 16 subscriptions | Plan over time comes from subscriptions; paid until `ended_at`, free afterwards | `sql/marts/02_workspace_plan_periods.sql` `-- #4:` |
| 5 | Two timestamp formats in `effective_from` | 20 rows | Parse both as UTC | `sql/staging/04_stg_workspace_plan_history.sql` `-- #5:` |
| 6 | User activity before `users.created_at` | 50 users | Keep `created_at`; add `first_seen_at` for activity metrics | `sql/staging/11_stg_users.sql` `-- #6:` |
| 7 | Run status case and spelling variants | 1,378 runs | Lower-case; `success` → `succeeded`, `canceled` → `cancelled` | `sql/staging/08_stg_enrich_runs.sql` `-- #7:` |
| 8 | Status `error` used alongside `failed` | 70 runs | Map to `failed`; original kept in `status_raw` | `sql/staging/08_stg_enrich_runs.sql` `-- #8:` |
| 9 | Stuck `running` runs with a dead heartbeat | 124 runs | New status `abandoned`; counted as failures, left out of durations | `sql/staging/08_stg_enrich_runs.sql` `-- #9:` |
| 10 | `started_at` 1–5 s before `created_at` (clock skew) | 117 runs | Queue wait clamped to 0 and flagged | `sql/staging/08_stg_enrich_runs.sql` `-- #10:` |
| 11 | Credit reserve never settled | 96 runs (2,161 credits) | Treated as unsettled; revenue = charges − refunds | `sql/marts/03_fct_runs.sql` `-- #11:` |
| 12 | Credits charged on failed, error or cancelled runs | 750 runs (15,841 credits) | Kept as partial charges; reported separately as leakage risk | `sql/marts/03_fct_runs.sql`, `70_q7_mrr.sql` `-- #12:` |
| 13 | Two JSON formats for provider calls | 120,161 old + 153,008 new | Both mapped into one set of columns | `sql/staging/07_stg_provider_calls.sql` `-- #13:` |
| 14 | Old format time is epoch milliseconds | 120,161 calls | `to_timestamp(ts / 1000.0)` (UTC) | `sql/staging/07_stg_provider_calls.sql` `-- #14:` |
| 15 | Provider names upper case in old format | 120,161 calls | `lower(provider)` | `sql/staging/07_stg_provider_calls.sql` `-- #15:` |
| 16 | Cost in dollars (old) vs cents (new) | 153,008 calls | Store dollars; cents ÷ 100 | `sql/staging/07_stg_provider_calls.sql` `-- #16:` |
| 17 | Non-200 calls have null outcome in new format | 8,078 calls | `outcome = 'error'` when HTTP status ≠ 200 | `sql/staging/07_stg_provider_calls.sql` `-- #17:` |
| 18 | Duplicate call rows | 2,159 extra rows | Deduplicate on call ID | `sql/staging/07_stg_provider_calls.sql` `-- #18:` |
| 19 | Missing calls (gaps in call IDs, 2–3 Nov) | 150 calls; 46 runs flagged | Can't be recovered: runs flagged, credits taken from the ledger, gap documented | `sql/staging/08_stg_enrich_runs.sql` `-- #19:` |
| 20 | Last provider call often after `finished_at` | 6,012 runs | A run is done at `finished_at`; durations come from `enrich_runs` | `sql/staging/08_stg_enrich_runs.sql` `-- #20:` |
| 21 | Event times in local offsets, not UTC | 32,226 events | Convert to UTC `timestamptz`; UTC dates everywhere | `sql/staging/10_stg_product_events.sql` `-- #21:` |
| 22 | `enrich_run` events don't match runs one-to-one | 37 events, 300 runs | `enrich_runs` is the source of truth for runs; events only for engagement | `sql/marts/40_q4_growth.sql` `-- #22:` |
| 23 | LinkedIn ad spend in AED (Jun–Sep) | 122 rows | Convert at 3.6725 AED per USD | `sql/staging/12_stg_ad_spend.sql` `-- #23:` |
| 24 | UTM source spelling variants | 46 rows | Mapping table source → channel | `sql/staging/00_reference.sql`, `13_stg_signup_attribution.sql` `-- #24:` |
| 25 | UTM medium variants, some contradicting the source | 33 rows | Channel taken from the source; medium is detail only | `sql/staging/13_stg_signup_attribution.sql` `-- #25:` |
| 26 | Campaign case and `-` vs `_` | 11 rows | `replace(lower(campaign), '-', '_')` | `sql/staging/13_stg_signup_attribution.sql` `-- #26:` |
| 27 | No first-touch UTM | 26 rows | Channel from referrer (organic search, referral) or `direct` | `sql/staging/13_stg_signup_attribution.sql` `-- #27:` |
| 28 | First and last touch differ | 15 rows | Both kept; Q6 uses first touch, last touch as comparison | `sql/staging/13_stg_signup_attribution.sql` `-- #28:` |
| 29 | `void` re-issued invoices | 3 invoices | Excluded from revenue and invoice counts | `sql/marts/05_monthly_revenue.sql` `-- #29:` |
| 30 | Same vendor person under several IDs | 94 records | Merged in the people step via shared email or slug | `sql/people/02_links_email.sql`, `03_links_linkedin.sql` `-- #30:` |
| 31 | Several emails per vendor person | 471 records | One row per (record, email); all used for matching | `sql/staging/15_stg_vendor_people_emails.sql`, `sql/people/02_links_email.sql` `-- #31:` |
| 32 | Vendor LinkedIn URLs in three styles | 2,022 records (+143 null) | Normalise to `linkedin.com/in/<lower-case slug>` | `sql/staging/14_stg_vendor_people.sql` `-- #32:` |
| 33 | Scraped profile URL variants | 1,043 records | Same normalisation as #32 | `sql/staging/17_stg_scraped_profiles.sql` `-- #33:` |
| 34 | CRM email upper case and trailing spaces | 135 contacts | `lower(btrim(email))` | `sql/staging/16_stg_crm_contacts.sql` `-- #34:` |
| 35 | Duplicate CRM contacts (same email) | 62 contacts | Merged in the people step by email | `sql/people/02_links_email.sql` `-- #35:` |
| 36 | Name as `LAST, First` in `last_name` | 61 contacts | Split on `, `; title-case the surname | `sql/staging/16_stg_crm_contacts.sql` `-- #36:` |
| 37 | Phone placeholders (`n/a`, `null`, `-`, blank) | 105 blank + 406 placeholder | → NULL | `sql/staging/16_stg_crm_contacts.sql` `-- #37:` |
| 38 | Phone in 4 formats, some without country code | 180 contacts without country code | Digits only, prefix `1` to 10-digit numbers, store `+1XXXXXXXXXX` | `sql/staging/16_stg_crm_contacts.sql` `-- #38:` |
| 39 | One phone number shared by many contacts (test numbers) | 589 contacts on 221 numbers | Never a matching key; shared numbers left out of the golden record | `sql/people/10_person.sql`, `sql/marts/50_q5_people.sql` `-- #39:` |
| 40 | Placeholders in company, title, city | company 67; title 110 + 36 blank; city 148 + 35 blank | → NULL | `sql/staging/16_stg_crm_contacts.sql` `-- #40:` |
| 41 | City spelling variants (`Bengaluru`, `München`, ` Area`, …) | vendor 746, CRM 403, scraped 905 | Mapping table to one canonical city | `sql/staging/00_reference.sql`, people staging files `-- #41:` |
| 42 | Abbreviated job titles (`PM`, `SWE`, `AE`, …) | vendor 860, CRM 448, scraped 620 | Mapping table backed by matched-pair evidence; titles never a matching key | `sql/staging/00_reference.sql`, people staging files `-- #42:` |
| 43 | Runs before `workspaces.created_at` | 2 runs (2 workspaces) | Keep `created_at`; plan periods start at `first_seen_at` | `sql/marts/01_dim_workspace.sql`, `02_workspace_plan_periods.sql` `-- #43:` |

"People staging files" are `sql/staging/14_stg_vendor_people.sql`, `16_stg_crm_contacts.sql` and `17_stg_scraped_profiles.sql`. Things that looked suspicious but checked out, such as retries, free repeats and the 429s, are listed under "Not problems" in [docs/data_problems.md](docs/data_problems.md#not-problems).

---

## Key decisions

All 53 decisions, each with the alternative considered, are in **[docs/decisions.md](docs/decisions.md)**. The ones that matter most:

- **Raw is an exact copy (decisions 1, 6, 7).** Raw columns are text, and blanks stay as `''`. Every fix happens in staging, so it can be checked and counted against the original.
- **Internal workspaces are flagged, not deleted (19).** They are left out of customer, revenue, growth and marketing metrics. They stay in quota and provider cost, because their calls use real quota.
- **A cancelled plan ends at `ended_at` (20).** `workspaces.plan` never records cancellations (#4), so plan over time is rebuilt from subscriptions.
- **Stuck runs become `abandoned` (23).** They count as failures in success rates but stay out of duration statistics, because they never finished.
- **Charges on failed runs are kept (25).** They match the hits delivered before the run stopped. They are reported separately as revenue a customer could dispute.
- **The December quota forecast takes the higher of run rate and trend (44).** This errs towards warning Ops early. Forecasts for the phone providers are flagged as low confidence.
- **MRR is tested and leakage is never summed (50, 51).** Start + movements = end is tested every month. Lost revenue and cost or risk are reported as separate totals.
- **Source trust comes from evidence, not from the golden record (52).** Recommending what the golden record already uses would be circular. The rules are derived independently, then compared: they match for 5 of 6 fields.

---

## How I used AI

- **Claude Code wrote the code** from detailed prompts.
- **Every step started with a plan** that I reviewed and approved before any file was written. Claude Code ran in its default mode, so it asked before every file edit.
- **A separate Claude chat acted as an independent reviewer and design partner.** It checked plans, and re-ran the build on its own copy of the data to verify the numbers.
- **I ran every build myself,** checked row counts and charts, and made all data and metric decisions: what counts as a problem, how to fix it, and how each metric is defined.
- **[CLAUDE.md](CLAUDE.md) holds the project rules for AI sessions.** For example: read the decision log first, tag every fix with its problem number, never run git, and show a plan before writing a file.

---

## Repo layout

```
build.py               one command: runs every step in order
requirements.txt       psycopg, matplotlib
pipeline/              Python steps called by build.py (load, staging, people, marts, charts)
sql/
  staging/             cleaning SQL, numbered in run order (00 = mapping tables)
  people/              people-merge SQL (rules 1–2, golden record)
  marts/               shared facts and dimensions (0x), then one file per question (10–70)
  tests/               data tests per layer; each returns failing rows
  profiling/           queries that found and counted the data problems
charts/                PNG charts, regenerated by every build
docs/
  findings.md          full answers to the 7 questions, with caveats
  data_problems.md     the 43 data problems, with evidence and queries
  decisions.md         decision log with alternatives
  tests.md             every test and what it checks
raw/                   source files, unchanged
BRIEF.md, DATA.md      the task and the data description
CLAUDE.md              project rules for AI sessions
```

---

## Known limitations

- **150 provider calls are missing** from 2–3 Nov (#19). They can't be recovered, so November quota usage is under-counted by at most 150 calls. Credits are unaffected because they come from the ledger.
- **The phone-provider forecasts are low confidence.** Phone launched on 15 Oct, so the provider_e and provider_f forecasts rest on about 1.5 months of data.
- **Provider cost covers API calls only.** It excludes infrastructure and staff, so margins in Q3 are upper bounds.
- **Rule 3 misses people who changed company or city.** A CRM contact and a scraped profile of the same person with a different company or city stay as two people unless an email or slug links them.
- **Small samples in Q6.** Channels have 2–17 signups, so one customer moves the rates a lot. Credit revenue covers Sep–Nov only.
- **Cancelled workspaces may still have paid access.** 16 of them still show a paid plan (#4). If that access is real, the exposure is larger than the $26 of provider cost reported.
