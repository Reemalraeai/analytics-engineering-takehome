# Decisions

Each entry records what was chosen, the main alternative, and why. Newest decisions are added at the end.

## Architecture

**1. Three layers in Postgres: `raw` → `staging` → `marts`**
- Alternative: clean the data while loading it.
- Why: raw stays an exact copy of the files, so every fix in staging can be checked against the original and counted for the data-problems table.

**2. One rebuild command: `python build.py`**
- Alternative: separate scripts run by hand in order.
- Why: the brief requires one command. `build.py` holds an ordered list of steps; each step's logic lives in its own file in `pipeline/`, so it stays readable as steps are added.

**3. A dedicated database, `reem_hyreflow_takehome`, created if missing and never dropped**
- Alternative: a generic name such as `hyreflow`, or asking the reviewer to create the database first.
- Why: a distinct name can't clash with a reviewer's existing databases, and creating it automatically keeps the rebuild to one command. Underscores avoid quoting. `DATABASE_URL` overrides the default.

**4. Paths resolved from the project folder, not the current working directory**
- Why: `python build.py` gives the same result from any folder.

**5. Raw data committed to the repo**
- Why: the rebuild must work from `raw/` after a clone. The files total 76 MB with none over 3 MB, within GitHub's limits.

## Raw load

**6. Every CSV column stored as TEXT, with no cleaning**
- Alternative: typed columns (dates, integers, booleans) at load time.
- Why: type conversion is a cleaning decision. TEXT accepts any value, so bad values (`yes` in a boolean, `N/A` in a phone) can't fail the load or be silently changed; staging converts them and counts what doesn't fit.

**7. Empty CSV cells stored as `''`, not NULL**
- Why: raw keeps the file exactly as delivered; staging decides what a blank means (`NULLIF(TRIM(col), '')`).

**8. JSONL lines stored whole in a `payload JSONB` column**
- Alternative: unpack fields during the load.
- Why: the provider-call logs change format partway through; keeping each line whole preserves both formats for staging to reconcile.

**9. The 91 daily provider-call files loaded into one table**
- Why: they are one dataset split by day; quota and cost questions need all days together.

**10. Lineage columns `_source_file` and `_line_no` on every raw table**
- Why: every row and every data problem can be traced to the exact file and row.

**11. Drop and recreate the schema on every run, inside one transaction**
- Alternative: truncate and reload, or load incrementally.
- Why: rebuilding from scratch makes repeated runs give the same result. One transaction means a failure rolls everything back and leaves the previous data intact. `DROP SCHEMA raw CASCADE` also drops dependent staging and marts objects, which is intended because every build rebuilds all layers in order.

**12. Bulk load with Postgres `COPY`**
- Alternative: one `INSERT` per row.
- Why: COPY streams all rows in one command; the full load of about 340,000 rows takes about 2 seconds.

**13. Stop the build on malformed input**
- Applies to: rows with the wrong number of values, invalid JSON lines, two files mapping to one table, headers clashing with lineage columns.
- Why: failing loudly is safer than padding, skipping or guessing, which would produce wrong numbers nobody notices.

**14. Independent row-count check after loading**
- Why: each file is re-counted separately from the loader and compared with `count(*)` in Postgres, so the check tests the loader instead of repeating its own count. A mismatch rolls back the build.

**15. psycopg and the Python standard library only for loading**
- Alternative: pandas or SQLAlchemy.
- Why: fewer dependencies, direct control over transactions and COPY.

## Working with AI

**16. Claude Code writes code from detailed prompts; I approve its plan first and run and verify the results myself**
- Why: AI speeds up the writing, while design decisions, checks and every number in the README stay mine.

**17. Data profiling: AI runs the profiling pass, I review each finding**
- Why: AI covers all tables quickly; I confirm counts by re-running queries and make the judgment calls on what counts as a problem and how to fix it.

## Data problem decisions

Numbers in brackets refer to rows in `docs/data_problems.md`.

**18. Blank `byok` means false (#2)**
- Alternative: keep NULL and leave the 5 workspaces out of BYOK splits.
- Why: they make only managed-key calls and have credit-ledger rows, which BYOK workspaces never have.

**19. Internal workspaces flagged with `is_internal`, not deleted (#3)**
- Alternative: exclude ws_015, ws_022 and ws_030 everywhere.
- Why: they aren't customers, so they're left out of customer, revenue, growth and marketing metrics. Their calls use real quota and cost real money, so they stay in quota usage and provider cost as a separate "internal" group.

**20. A cancelled subscription's paid plan ends at `ended_at` (#4)**
- Alternative: keep the plan until the end of the last paid invoice period.
- Why: `ended_at` is when the customer left; after it the workspace is on free. The last invoice period can still run past `ended_at` because there is no proration.

**21. `users.created_at` kept; `first_seen_at` added for activity metrics (#6)**
- Alternative: overwrite `created_at` with the first activity.
- Why: raw values stay unchanged, while `first_seen_at = least(created_at, first run, first event)` stops activity appearing before a user exists.

**22. Run status `error` mapped to `failed`, original kept in `status_raw` (#8)**
- Alternative: keep `error` as a separate status.
- Why: error runs behave like failed runs (all finished, most charged for partial work); `status_raw` keeps the original.

**23. Stuck runs become `abandoned` (#9)**
- Alternative: count them as still running, or drop them.
- Why: a heartbeat more than 1 hour older than the end of data means the worker is dead (the longest finished run took 59 min). They count as failures in success rates, are excluded from duration statistics, and their count is reported separately.

**24. Negative queue wait clamped to 0 and flagged (#10)**
- Alternative: exclude the 117 runs from queue-time statistics.
- Why: the 1–5 s gaps are clock skew, not real waits. `greatest(started_at, created_at)` keeps the runs in the stats, and a flag column shows which ones were adjusted.

**25. Charges on failed, error and cancelled runs are kept (#12)**
- Alternative: treat them as a billing bug that should have been released.
- Why: they match the hits delivered before the run stopped, so they are legitimate partial charges. They are reported separately.

**26. The 150 missing provider calls are a documented gap, not estimated (#19)**
- Alternative: estimate the missing calls from the ledger.
- Why: an estimate would be a guess presented as data. Credits come from the ledger, which is complete.

**27. A run is done at `finished_at` (#20)**
- Alternative: the time of the run's last provider call.
- Why: `finished_at` is what the product recorded as done, and run duration is measured from enrich_runs.

**28. UTM sources mapped to ad platforms (#24)**
- Mapping: `fb`, `facebook`, `instagram`, `meta` → meta_ads; `adwords`, `google`, `Google` → google_ads; `LinkedIn`, `linkedin`, `lnkd` → linkedin_ads; `Newsletter`, `newsletter` → email.
- Why: these are the platforms in ad_spend, so signups can be joined to what each channel cost.

**29. First touch is the main attribution for Q6 (#28)**
- Alternative: last touch.
- Why: first touch credits the channel that brought the workspace in. Last touch is shown as a comparison.

**30. Titles are never a matching key; abbreviations mapped where the evidence supports it (#42)**
- Mapping: AE → Account Executive, Data Eng. → Data Engineer, EM → Engineering Manager, Mktg Manager → Marketing Manager, PM → Product Manager; SWE, Software Developer and Software Engineer → Software Engineer.
- Alternative: keep SWE and Software Developer separate, because neither pairs with a single full title over 90% of the time.
- Why: for email-matched vendor/CRM pairs, the first five each pair with one full title in over 97% of informative pairs. SWE and Software Developer pair only within the SWE / Software Developer / Software Engineer group (100%), so the three are one title.

## Staging

**31. Staging builds tables, not views**
- Alternative: views over `raw`.
- Why: the people merge and the marts read staging many times; tables are computed once per build, and the staging tests check the exact rows later steps use.

**32. One staging table per source table, cleaning only**
- Alternative: join or merge sources while cleaning them.
- Why: each fix stays next to the table it applies to and can be counted against raw. Combining sources (such as merging people) is a separate step with its own rules and tests.

**33. Raw values kept beside cleaned ones**
- Examples: `status_raw`, `phone_raw`, `title_raw`, `city_raw`, and the lineage columns `_source_file` and `_line_no`.
- Alternative: keep only the cleaned value.
- Why: every fix can be checked against the original value, and every row traced back to its file and line.

**34. Mapping tables in `sql/staging/00_reference.sql`**
- Tables: `ref_internal_workspaces`, `map_channel`, `map_city`, `map_title`.
- Alternative: long `CASE` expressions inside each staging query.
- Why: each mapping is written once, is easy to read and review, and is shared by every table that needs it (city and title are used by all three people sources).

**35. Tests are queries that return the failing rows, run inside the build transaction**
- Alternative: a separate test run after the build, or tests that return only pass/fail.
- Why: a failed test rolls back the whole step, so a wrong table is never left behind, and the error shows the rows to investigate.

## People merge

**36. Three matching rules: email, LinkedIn slug, and name + company + city for CRM↔scraped only**
- Alternative: also match on name alone, title or phone.
- Why: email and LinkedIn slug identify one person. Names repeat across different people, titles are shared by many, and phone numbers are shared test numbers (#39). Name + company + city is needed because CRM and scraped share no identifier, and it is used only between those two sources.

**37. Rule 3 only when there is one group on each side and no LinkedIn conflict**
- Alternative: match on the key whenever it is shared.
- Why: name + company + city is weaker evidence than an email or a slug. A key is used only when its CRM records all belong to one group and its scraped records all belong to one group after rules 1 and 2 (CRM duplicates already merged by email count as one). A merge that would put two LinkedIn slugs into one person is skipped. Validated at 241/243 correct on vendor-confirmed pairs.

**38. Union-find grouping**
- Alternative: pairwise matches only, with no chains.
- Why: records connected directly or through a chain of links (vendor↔CRM by email, vendor↔scraped by slug) are one person. Union-find groups them in one pass, in Python, using the standard library only.

**39. Deterministic person_id**
- Rule: `p_` + a 5-digit number, numbered by the smallest `(source, record_id)` in each person.
- Alternative: a random or sequence-based ID.
- Why: every rebuild gives the same IDs, so the build stays repeatable and IDs can be referenced across runs.

**40. Golden record rules (`people.person`)**
- Name: vendor, then CRM, then scraped (vendor keeps accents).
- Email: a vendor work email, then the CRM email, then a vendor personal email.
- Phone: the most recent CRM phone not shared with another person; NULL if all are shared.
- Title, company, city: the non-null value from the most recently updated record.
- Each field records its source in a `<field>_source` column.
- Why: vendor names keep accents, and a work email is the address to reach a B2B contact on; only the CRM has phones, and a shared number isn't the person's; title, company and city change over time, so the newest value wins.

**41. Match evidence kept in `people.match_links` and `people.match_skipped`**
- Alternative: keep only the final `person_source_map`.
- Why: every merge can be explained by the link and rule behind it, and every rule-3 candidate that was not merged is logged with the reason (ambiguous or LinkedIn conflict).

**42. Result: 2,981 unique people, 161 rule-3 merges**
- From 4,966 source records (2,165 vendor, 1,259 CRM, 1,542 scraped).
