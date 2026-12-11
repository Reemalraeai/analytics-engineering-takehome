# Findings

Answers to the seven questions in `BRIEF.md`. Every number comes from a table in schema
`marts` (named under each answer), and every chart is in `charts/`. Period: usage data
covers 1 Sep to 30 Nov 2026; signups go back to May, billing and ad spend to June.
"Customers" excludes the three internal workspaces (decision 19).

---

## 1. "Customers say enrichment is slow. Is it?"

**For most runs, no; for the slowest tenth, yes, and the delay is the queue, not the
enrichment.** Half of customer runs finish within about 33 s, but the slowest 10% take
about 7 min (p90 421 s in November), and p90 queue wait alone is 6.5 min: those runs
spend their time waiting for a worker, while p90 processing is only 39 s. Retries are the worst case: a run re-queued after its worker died
takes 29 min at p90 on its second attempt and 58 min on its third (243 and 122 runs),
against 5 min on the first. Processing itself has slowed: p90 rose from 30 s in September
to 39 s in November. Phone enrichment launched on 15 Oct, and its providers are the
slowest (p90 4.6-5.8 s per call). From the week of 9 Nov provider_c rate-limits 28% of
its calls (HTTP 429), and its p90 latency went from 1.3 s to 3.2 s. Failures also rose:
9.8% of runs in September, 13.2% in November (failed + abandoned).

- Charts: `q1_weekly_timing.png`, `q1_outcomes.png`, `q1_slowness_breakdown.png`, `q1_provider_latency.png`
- Tables: `q1_monthly_summary`, `q1_weekly_timing`, `q1_weekly_outcomes`, `q1_slowness_by_dimension`, `q1_provider_weekly`, `q1_changelog`
- Caveats:
  - Processing and end-to-end times use succeeded and failed runs only; abandoned runs never finished (decision 43).
  - Queue wait was clamped to 0 on 117 runs with clock skew (#10).
  - The first week has 6 days of data, and the 1-day week of 30 Nov is left off the charts.

## 2. "Who is eating our provider quota, and are we going to run out?"

**One customer, and yes, on one provider.** ws_014 Northpoint Recruiting made 33% of all
quota calls in Sep-Nov and 44% in November. The three internal workspaces used 9%, more
than any customer except ws_014. provider_e (phone) used 106% of its November quota
(4,891 of 4,600 calls) and passed it on 27 Nov. At November's rate it will need 5,054
calls in December, 110% of its 4,600 quota. Every other provider is forecast at 67% of
its December quota or less.

- Charts: `q2_quota_vs_forecast.png`, `q2_nov_cumulative.png`, `q2_top_workspaces.png`
- Tables: `q2_quota_monthly`, `q2_nov_daily_cumulative`, `q2_top_workspaces`, `q2_dec_forecast`
- Caveats:
  - The provider_e and provider_f forecasts are low confidence: phone launched on 15 Oct, so they rest on about 1.5 months. provider_e's trend actually points down (its October daily rate was above November's), so its flag comes from the run rate.
  - provider_c's November is held down by its HTTP 429s, which don't count against quota.
  - Up to 150 calls lost on 2-3 Nov are not counted (#19).

## 3. "Are we losing money on any customers?"

**Not overall: none of the 42 subscribed workspaces (1, ws_010, never paid: its only
invoice failed) has a negative margin, but 5 lose money on usage alone.** In Sep-Nov
they brought $37,089 in revenue ($33,361 subscriptions,
$3,728 credits) against $2,805 in provider cost, a margin of $34,284. For 5 customers,
all on the scale plan (the cheapest credits), the credits they paid were below the
provider cost of their calls. ws_045 Primeharbor Staffing is the clearest at -$137; the
other four are between -$2 and -$15. Free-plan workspaces cost $90 in provider fees (26
of 28 have some cost and no revenue). The three internal workspaces cost $363.

- Charts: `q3_margin_by_customer.png`, `q3_segments.png`
- Tables: `q3_workspace_margin`, `q3_segment_summary`, `monthly_revenue`
- Caveats:
  - Subscription revenue is paid invoices, one billing month at a time (annual = price / 12) and only while the subscription is active. Failed and refunded invoices are listed separately (decision 46).
  - Provider cost covers calls only, not infrastructure or staff.

## 4. "Are we growing? I need something for investors."

**Usage is growing, revenue is not: November reversed five months of MRR growth.** MRR
at month end grew from $2,010 in June to $13,879 in October. It fell to $9,467 in
November, as paying workspaces dropped from 39 to 26. Usage kept growing:
- runs went from 2,037 in September to 3,981 in November;
- active users went from 156 to 200;
- active workspaces went from 45 to 60.

New signups peaked at 15 a month in August and September, then fell to 14 in October and
7 in November.

- Chart: `q4_growth.png`
- Table: `q4_monthly_growth`
- Caveats:
  - Usage metrics start on 1 Sep 2026.
  - Runs count every request, free repeats included. `runs_executed` excludes them: 2,878 in November, flat on October's 2,865, so part of November's run growth is repeated requests.

## 5. "How many unique people do we actually have, and which source should we trust for what?"

**2,981 unique people from 4,966 source records; half of them (1,499) appear in more than
one source.**
- 406 people appear in all three sources.
- 1,482 appear in only one: 729 vendor-only, 402 scraped-only, 351 CRM-only.

Which source to trust is decided from the evidence alone (decision 52): the highest
coverage among sources that agree with the others at least 90% of the time, with ties
going to the fresher source. Per field:
- **Email:** vendor (71% of people, work addresses), with the CRM as fallback (41%). No independent agreement check exists (email is a matching key), so coverage decides.
- **LinkedIn:** vendor (66%), then scraped (52%). Coverage decides, for the same reason.
- **Phone:** the CRM is the only source. Once shared test numbers are removed, only 5.5% of people have a usable phone.
- **Title:** scraped. No source agrees with the others 90% of the time (83-86%), so titles go stale and the freshest source wins: scraped, with a median age of 46 days.
- **Company:** vendor (71%). All three sources clear 90% agreement (CRM 98%, scraped 92%, vendor 95%), and vendor has the most coverage.
- **City:** vendor (63%). All three sources agree 100%.

**Our golden-record rules are confirmed for 5 of 6 fields.** For email, LinkedIn,
phone, title and company, `people.person` already takes the value most often from the
recommended source. The exception is city: the golden record takes the newest value, so
it mostly uses scraped (48% of people), while the evidence points to vendor. Every source
agrees on city, so this changes no value. It is a reason to simplify the rule, not a data
problem.

The trade-off is freshness: vendor records have a median age of 113 days, the CRM 61 and
scraped profiles 46.

- Charts: `q5_overlap.png`, `q5_field_scorecard.png`
- Tables: `q5_source_overlap`, `q5_field_coverage`, `q5_field_agreement`, `q5_source_freshness`, `q5_field_scorecard`
- Caveats:
  - Agreement on a field used for matching is high by construction, so it is left out of the agreement rate the recommendation uses (decision 52).
  - The email, LinkedIn and phone recommendations rest on coverage alone: no independent agreement check exists for them.
  - The vendor-CRM email agreement (86%) is shown in `q5_field_agreement` only.

## 6. "Which channels bring us customers who actually pay, and what does each one cost us?"

**LinkedIn Ads and referrals bring payers; Meta does not.** By first touch:
- **LinkedIn Ads:** all 17 signups became paying (11 still are). That cost $1,370 per paying customer, and returned $1.31 for each $1 spent.
- **Google Ads:** 7 of 15 paid, at $2,670 each and $0.36 back per $1.
- **Meta Ads:** 2 of 13 paid, at $4,330 each, and neither is still paying.
- **Referral:** 8 of 8 paid, with no ad spend, and $20,668 of revenue.
- **Organic search:** 7 of 13 paid, with no ad spend.

Attribution changes the picture. By last touch, Google Ads gets 30 signups and 20 payers
($935 per paying customer), and LinkedIn gets 11 ($2,117 each). So Google Ads is often
the last click before signup for workspaces first reached through another channel.

- Chart: `q6_channels.png`
- Table: `q6_channel_summary` (first and last touch)
- Caveats:
  - Revenue = paid subscription invoices (Jun-Nov) + credit revenue. Credit data covers Sep-Nov only.
  - Channels are small (2-17 signups), so one customer moves the rates a lot.

## 7. "What's our MRR, how is it moving, and where are we leaking revenue?"

**MRR is $9,467 at the end of November, down from a $13,879 peak in October.** New
subscriptions added $1,800-$2,750 a month from June to September. October's growth came
mostly from 9 upgrades (+$3,150 expansion). In November, 16 cancellations removed $4,826
while new subscriptions added only $414. Leakage, in two kinds that are never added
together:
- **Lost revenue: $2,339.**
  - 10 failed invoices ($2,140); 8 of those subscriptions are still active, so this is money we could still collect.
  - 1 refunded invoice ($199).
- **Cost or risk: $893.**
  - $452 of credits charged on failed or cancelled runs (706 runs, could be disputed).
  - $363 of provider cost from internal workspaces on a paid plan with no subscription.
  - $53 of credits held on abandoned runs and never settled.
  - $26 of provider cost from 16 workspaces that cancelled but still show a paid plan.

- Charts: `q7_mrr_bridge.png`, `q7_leakage.png`
- Tables: `q7_mrr_monthly`, `q7_mrr_movements`, `q7_leakage_items`, `q7_leakage_summary`, `q7_leakage_by_type`
- Caveats:
  - The 16 cancelled workspaces still show a paid plan in `workspaces.plan` (#4). Here their plan ends at the cancellation (decision 20), so if they still have paid access, the exposure is larger than their provider cost.
  - Credit amounts use each plan's price per credit at run time (0 on the free plan).
