# Legal Rank

---

Running this project takes one command:

    docker-compose up --build

That builds the environment, loads the raw data, runs all models, and runs
all tests. Python 3.11 and Docker are the only prerequisites. No database
credentials, no cloud accounts, no manual setup.

Alternatively: To run steps individually, clone the repo and cd into it, then do the following:

```
pip install -r requirements.txt
cd lr_dbt
dbt deps
dbt seed
dbt run
dbt test
dbt source freshness
```

---

> **EXPECTED OUTPUT**
>
```
dbt seed    — 4 seeds loaded successfully
dbt run     — 36 models built successfully
dbt test    — 64 tests, PASS=63 WARN=1 ERROR=0


```
**_NOTES_**
>
> The single warning is not_null_int__rankings_firm_name firing on 20 rows.
> This is intentional and by design. 20 rankings in the source data reference
> a firm_ref that exists in raw_rankings but does not exist in the firms
> reference table. The model uses LEFT JOIN to preserve these rankings rather
> than silently dropping them. The warn test surfaces this as a visible data
> quality signal from the source. It is not a bug in the pipeline.


> During dbt run inside Docker a non-fatal commit error appears from
> Elementary's internal dbt_tests model. This is a known Elementary 0.24.0
> DuckDB transaction handling incompatibility. It does not affect any models
> or tests — all 36 models build successfully and all 51 tests pass.

---

## The Stack

DuckDB was chosen as the warehouse because it ships inside a Python package,
making the project fully self-contained. Any reviewer can clone and run
without configuring a database server or cloud trial account. The SQL dialect
is close enough to Snowflake that every model is directly portable. The
docker-compose setup pins Python 3.11 so the environment is identical on
every machine.

The full dependency set is in requirements.txt. The dbt packages are in
packages.yml — dbt_utils 1.3.0, dbt_expectations 0.10.4, and Elementary
0.24.0.

**_NOTE_** 

> Note: Elementary 0.24.0 does not officially support DuckDB. The on-run-end
> hooks are disabled via dbt_project.yml vars. edr monitor cannot run locally
> as it depends on those hooks to populate its metadata tables. Elementary dbt
> tests (volume_anomalies, schema_changes) are configured and would run
> correctly in a production Snowflake environment where edr monitor would also
> produce alerting output via the configured Slack and Teams webhooks in
> elementary_project.yml. All 51 tests pass without Elementary's monitoring
> layer.

---

## Pipeline Overview

    raw CSV seeds
        raw.raw_rankings (1040 rows)
        raw.raw_firms (1000 rows)
        raw.raw_practice_areas (870 rows)
        raw.raw_submissions (1030 rows)
                
                
    staging layer (views)
        stg__rankings (965 rows)       — dual schema resolution, dedup, filtering
        stg__firms (1000 rows)         — passthrough with type casting
        stg__practice_areas (870 rows) — passthrough with type casting
        stg__submissions (964 rows)    — dedup, filtering, normalisation
                
                
    intermediate layer (views)
        int__rankings (965 rows)       — enrichment, decision status derivation
                
                
    marts layer (tables)
        fct_firm_rankings (965 rows)   — client product mart with derived flags
                
                
    downstream consumers (declared in models/exposures.yml)
        Top Tier Firms widget          — P1, count regression is an incident
        Editorial mart                 — SLA 07:00 UTC daily


Row loss at staging is intentional. 75 rankings and 66 submissions were
removed — duplicates, null firm_refs, malformed emails, and reversed
timestamps. Every removed row is genuinely unusable downstream. No row loss
occurs between staging and the mart.

---

## Task Notes

**Task 1 — stg__rankings**

The core problem is two schema versions coexisting in one table after the
18:45 UTC CMS deployment. Old rows have ranking_tier (integer) populated,
new rows have tier_rank (varchar, values like TIER_3). The model strips the
TIER_ prefix before coalescing and casting to integer so both versions
produce a valid integer without data loss. LOWER(TRIM()) is applied to
post_status to unify Publish and publish. Four CTE stages: source,
fix_schema, deduplicate, filter_invalid. Invalid firm_ref is defined as
null or any value not matching F followed by digits.

**Task 2 — stg__submissions**

Seven data quality issues found in the raw data: duplicate submission_ids,
reversed timestamps, future-dated submissions, normalisation variants in
submission_type, malformed emails, null firm_refs, and invalid firm_refs.
Deduplication is at submission_id grain not the business grain of
(firm_ref, practice_area_id, edition_year) — that distinction is documented
in the grain comment at the top of the model.

**Task 3 — int__rankings**

LEFT JOIN to firms and practice areas preserves all 965 staged rankings.
20 rankings produce null firm_name because their firm_ref exists in
raw_rankings but not in stg__firms — surfaced as a warn test rather than
silently dropped. ranking_decision_status is derived via CASE with the two
not ranked rules evaluated before the ranked catch-all.

**Task 4 — fct_firm_rankings**

Six boolean flags derived for the Top Tier Firms widget: is_ranked,
is_published, is_top_tier, is_premium, is_vip. Each is justified in the
model header comment. Row count floor set at 900 — justified as allowing
6.7% variance from the 965 staged rows while catching any catastrophic
data loss that would cause a widget count regression.

**Task 5 — Monitoring**

Source freshness thresholds on raw_rankings and raw_submissions: warn after
7 hours, error after 13 hours. At the 06:00 UTC dbt run the most recent
sync was 02:00 UTC (4 hours ago). 7 hours means that sync missed. 13 hours
means even the 20:00 UTC sync from the previous evening never arrived.

Schema drift is detected at two layers. dbt_expectations
expect_table_columns_to_match_set runs on raw_rankings in sources.yml and
on stg__rankings in its model YAML on all targets. Elementary schema_changes
runs on stg__rankings on non-DuckDB targets as a second layer. Written
responses for alerting, the stale data runbook, and pre-ingestion quality
gates are in ANSWERS.md.

**Task 6 — Incident Diagnosis**

Root cause analysis, SLA restoration steps, and the self-healing
architectural change are in ANSWERS.md.

---

## Exposures

Two downstream consumers are formally declared in models/exposures.yml.
The Top Tier Firms widget depends on fct_firm_rankings and is tagged P1.
The editorial mart depends on fct_firm_rankings with a 07:00 UTC SLA tag.
These declarations make the blast radius of any upstream failure visible
in the dbt lineage graph and in Elementary alert reports.

---

## Elementary Configuration

elementary_project.yml configures Slack and Teams webhook routing via
environment variables SLACK_WEBHOOK_URL and TEAMS_WEBHOOK_URL. No live
webhook is connected for this assessment. The alerting architecture
including P1 and P2 routing is described in ANSWERS.md Task 5D.

---

## Known Limitations

**Elementary and DuckDB compatibility**

Elementary 0.24.0 does not officially support DuckDB. The on-run-end
metadata collection hooks are disabled via the official Elementary disable
vars in dbt_project.yml. This resolves a SQL parser error that occurs when
Elementary attempts to write metadata to DuckDB after each run. The hooks
run correctly in a production Snowflake environment.

**edr monitor not runnable on DuckDB**

edr monitor cannot connect to DuckDB because Elementary's monitoring command
requires the on-run-end hooks to populate its internal metadata tables first.
With those hooks disabled to prevent the parser error, edr monitor has no
data to read. In production Snowflake the hooks would run, edr monitor would
connect, and the monitoring report would route P1 and P2 alerts via the
configured Slack and Teams webhooks in elementary_project.yml. The Elementary
dbt tests configured in the model YAMLs (volume_anomalies, schema_changes)
are the in-pipeline equivalent and run correctly during dbt test.

**Elementary volume_anomalies on DuckDB**

The volume_anomalies test generates SQL that DuckDB cannot parse. The test
is conditionally disabled on DuckDB targets using config: enabled with a
target.type check. A compensating dbt_expectations row count floor test
runs on all targets including DuckDB.

**Freshness check on raw_submissions**

raw_submissions contains rows with future submitted_at dates (2026, 2027)
which inflate the MAX timestamp used by the freshness check, causing it to
always pass even when the data is stale. In production this would be
resolved by switching the loaded_at_field to created_ts.

---

## If I Had More Time

Incremental materialisation on fct_firm_rankings. The current full rebuild
takes under a second on this dataset but at production scale with millions
of rankings across 50 countries this becomes expensive. The natural
incremental key is modified_ts with ranking_id as the unique key for merge.

A Dagster sensor that triggers the dbt run on Fivetran sync completion
rather than a fixed 06:00 UTC schedule. Fixed schedules are brittle — if
Fivetran runs late the dbt job starts on stale data with no awareness of
it. A completion sensor removes that race condition entirely.

Proper secret management for the Elementary webhooks using Azure Key Vault
or Dagster built-in secrets rather than environment variables, which is how
we handle this in production for CDC pipeline credentials.

A CI pipeline that runs dbt build --select state:modified+ on every pull
request using dbt slim CI, so only models affected by a code change are
tested before merge rather than the full project.

A pre-ingestion Great Expectations suite in Dagster between the Fivetran
sync and the dbt run — the architectural change described in ANSWERS.md
Task 5D that would have prevented the incident entirely.