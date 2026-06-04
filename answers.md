# ANSWERS

---

## Task 5C — Schema Drift Tool Justification

Two tools are layered for different reasons.

At the source layer, dbt_expectations.expect_table_columns_to_match_set is
declared on raw_rankings in sources.yml. It requires no historical baseline,
runs on all target types including DuckDB, and fires before any transformation
executes. At the staged model layer the same test runs on stg__rankings,
catching drift introduced by the transformation itself. Elementary
schema_changes is also configured on stg__rankings but enabled only on
non-DuckDB targets as a second layer in production Snowflake.

dbt_expectations was chosen as the primary tool because it compares against
a declared column list in the YAML which is always available. Elementary
schema_changes requires a populated metadata baseline from prior runs and
produces no signal on a fresh environment.

---

## Task 5D

### 1. Downstream Dependency Alerting

When schema drift fires on stg__rankings, dbt's lineage graph surfaces the
blast radius immediately. Running dbt test --select stg__rankings+ tests every
downstream model in one command — in this project that means int__rankings and
fct_firm_rankings. models/exposures.yml formally declares the Top Tier Firms
widget as a downstream consumer of fct_firm_rankings, so when Elementary
edr monitor runs in production the alert includes the widget name, owner email,
and P1 tag alongside the broken model name.

### 2. Alerting Tiers

P1 conditions that page on-call immediately via PagerDuty at any hour:
fct_firm_rankings row count drops below 900 (the exact failure mode from the
incident), schema drift error on raw_rankings or stg__rankings (caused the
06:00 UTC run failure in the incident), source freshness error on raw_rankings
exceeding 13 hours (even the previous evening sync never landed). PagerDuty
is used rather than Slack alone because overnight notifications can be missed
and PagerDuty provides escalation and acknowledgement tracking.

P2 conditions routed to Slack data-alerts and Teams data-ops during business
hours: source freshness warning between 7 and 13 hours on raw_rankings,
volume anomaly warning on stg__rankings above the row floor, new values
appearing in the post_status accepted_values warn test.

### 3. Stale Data Runbook at 07:30 UTC

Step 1: Run SELECT MAX(modified_ts) FROM fct_firm_rankings to confirm
staleness, then dbt source freshness to determine whether the problem is in
Fivetran or dbt. Two minutes, determines which branch applies.

Step 2: If Fivetran, re-trigger the RANKINGS sync manually from the dashboard
and wait for completion before proceeding.

Step 3: If dbt, open the Dagster run and find the first failed node. If schema
drift, check with the CMS team before changing any model code.

Step 4: Run dbt build --select stg__rankings+ --full-refresh and monitor in
Dagster until fct_firm_rankings is green.

Step 5: Confirm MAX(modified_ts) reflects today. Run dbt test --select
stg__rankings+. Notify editorial and client products teams by name. Log the
incident with root cause and resolution time.

### 4. Pre-ingestion Quality Gate

Replace the fixed 06:00 UTC Dagster schedule with a Fivetran sync completion
sensor. A Great Expectations suite runs between the sync signal and the dbt
run, validating column presence, row count delta from the previous sync, and
null rates on firm_ref and ranking_tier. If the suite fails the dbt run is
blocked and a P1 alert fires with the specific failure message before any
model has run, giving the on-call engineer a precise diagnosis rather than a
cascade of model failures at 06:15 UTC with the 07:00 UTC deadline approaching.

---

## Task 6 — Incident Diagnosis

### 1. Root Cause of Each Test Failure

The Fivetran log is the key evidence: sync cursor reset to
updated_at > 2025-01-10 08:00:00, four days behind the actual sync date of
2025-01-14, causing 847 rows to be re-inserted as duplicates alongside
existing rows.

unique_stg__rankings_ranking_id, 847 results: The cursor reset caused
Fivetran's append-only sync to insert 847 rows that already existed, creating
exact ranking_id duplicates. The deduplication in stg__rankings uses
ROW_NUMBER() ordered by modified_ts descending. When duplicate rows share
identical modified_ts values which they do when the CMS did not update them
between syncs — row number assignment is non-deterministic across parallel
threads and both rows can survive into the output.

not_null_stg__rankings_firm_ref, 12 results: The re-synced batch of 847
rows included 12 records with null firm_ref. These were part of the historical
data loaded by the cursor reset. The evidence is circumstantial, the 12
nulls appeared in the same sync that introduced the 847 duplicates, pointing
to the cursor reset as the common cause.

accepted_values warn on post_status, 34 results: The cursor reset re-synced
rows from 2025-01-10, four days before the 18:45 UTC CMS deployment that
changed post_status casing from Publish to publish. Those pre-deployment rows
carry the old Publish casing which fails the accepted_values test configured
to expect only lowercase values. The task description explicitly documents
this casing change as part of the incident.

### 2. Restore the 07:00 UTC SLA Within 30 Minutes

Minutes 0 to 5: Reset the Fivetran cursor to updated_at > 2025-01-14 in the
dashboard immediately. Fixing the cursor first prevents the duplicate re-sync
recurring on the next scheduled run while cleanup is in progress.

Minutes 5 to 15: Identify and remove duplicate rows from raw_rankings. First
confirm the scope:

    SELECT ranking_id, COUNT(*) as cnt
    FROM raw.raw_rankings
    GROUP BY ranking_id
    HAVING COUNT(*) > 1
    ORDER BY cnt DESC
    LIMIT 10;

Then remove duplicates keeping the row with the latest modified_ts. This step
requires data lead approval before executing a DELETE on a raw table in
production.

Minutes 15 to 25: Run dbt build --select stg__rankings+ --full-refresh and
monitor in Dagster until fct_firm_rankings shows green.

Minutes 25 to 30: Confirm SELECT COUNT(*) FROM fct_firm_rankings matches
yesterday within expected variance. Run dbt test --select stg__rankings+ and
confirm zero errors. Notify editorial and client products teams and log the
incident with root cause, resolution time, and follow-up actions.

### 3. Architectural Change for Self-Healing

Enable upsert mode on the Fivetran RANKINGS connector with ranking_id as the
primary key. A cursor reset then produces updates to existing rows rather than
duplicate inserts. The raw table always contains exactly one row per ranking_id
regardless of re-sync behaviour, making the deduplication in stg__rankings a
safety net rather than the primary defence and the unique test a confirmation
that upsert worked correctly rather than the first signal of a problem.