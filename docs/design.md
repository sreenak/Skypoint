# SkyPoints member pipeline — design

## 1. Problem in one paragraph

A source system sends two feeds every day: a pipe-delimited **member profile
flat file** and a **JSON feed of mileage redemptions**. Members must be split
into one table per country (`Table_India`, …). A member who moves country must
exist in exactly one country table — the one from their **latest record**.
Volume is billions of records per day, and the samples show the source data is
messy (see `data-quality-findings.md`).

## 2. Layered architecture (medallion-style)

```
 source files ──► RAW / LANDING ──► STAGING ──────────► COUNTRY TARGETS
 (.txt, .csv)     all VARCHAR,      typed, normalised,   table_usa, table_india,
                  + file metadata   Age, Stale_Member,   table_australia, …
                  (lossless)        dq_status            (latest record wins)
                                        │
                                        └──► DQ_ISSUES (one row per rule hit)

 JSON feed ──────► RAW_REDEMPTION_FEED (VARIANT/jsonb) ──► REDEMPTIONS (flattened,
                                                           one row per txn_id)
```

| Layer | Why it exists |
|-------|---------------|
| **Raw / landing** | Lossless copy of what the source sent. Every column VARCHAR so a bad value can never fail the load or be silently coerced (the spec's own staging table lost DOB's leading zero by doing exactly that). Carries `load_batch_id`, `file_name`, `file_date`, `line_no` for lineage and replay. |
| **Staging** | Typed and normalised (dates parsed with explicit per-column formats, country aliases resolved, null tokens removed), derived columns **Age** and **Stale_Member**, and a `dq_status` per row. Keeps *all* history, including rejected rows, so any target can be rebuilt. |
| **Country targets** | One table per country, exactly one row per member across all of them. Fed only from non-rejected staging rows. |
| **DQ issues** | One row per rule violation (batch, line, column, value, rule, severity). Makes quality measurable and drives the dashboard. |

## 3. Key decisions

1. **Business key = `member_id`, not `member_name`.** The spec marks Member
   Name as the key column; that cannot be right for millions of members. We
   key on Member ID and *report* name collisions. For the legacy country
   extracts, which have no global ID, the adapter falls back to the spec's key
   (normalised name) and records `key_strategy='NAME'` so it is never confused
   with a real ID.
2. **"Latest record wins" ordering** — deterministic, total order:
   `file_date DESC, last_flight_date DESC NULLS LAST, load_batch_id DESC, line_no DESC`.
   The file's business date is the source of truth for "latest"; flight date
   breaks ties for files from the same day; batch/line make it deterministic.
3. **Target maintenance is idempotent.** For every member key touched by a
   batch the winner is recomputed from staging history, the key is deleted
   from *every* country table and the winner inserted into its own. Re-running
   a batch, or loading days out of order, gives the same result.
4. **Never guess a date.** `1052022` reads as both *Jan 05 2022* and
   *Oct 5 2022*. Ambiguous values are rejected with `AMBIGUOUS_DATE` instead of
   corrupting Stale_Member and the "latest wins" ordering.
5. **Age / Stale_Member are computed against an explicit `as_of_date`** (the
   run date by default) rather than `CURRENT_DATE` buried in SQL, so a re-run
   of yesterday's batch is reproducible and tests are deterministic.
   `Stale_Member = days(as_of_date − last_flight_date) > 90`. A member who has
   never flown falls back to the enrollment date (documented assumption).
6. **Countries are reference data**, not code: `countries(code, name,
   target_table, aliases)`. Adding a country = one row + one table.
7. **Redemptions are keyed on `txn_id`; newest `feed_date` wins**, so a
   `PENDING` → `COMPLETED` change updates in place. Orphans (unknown
   member_id) are kept and flagged, because profiles can arrive late.

## 4. Joining redemptions back to member profiles

`redemptions.member_id = <country table>.member_id`. Because a member lives in
exactly one country table, a `members_current` view (`UNION ALL` of the
country tables) gives a single join target:

```sql
SELECT m.member_id, m.member_name, m.country_code, m.tier_code,
       SUM(r.miles_redeemed) FILTER (WHERE r.status = 'COMPLETED') AS miles_redeemed
FROM members_current m
LEFT JOIN redemptions r ON r.member_id = m.member_id
GROUP BY 1,2,3,4;
```

* `LEFT JOIN` from members → members with no redemptions still appear.
* Redemptions with no matching member are found with the anti-join
  (`ORPHAN_REDEMPTION` check) and re-checked after each profile load.
* In Snowflake, cluster `redemptions` on `(member_id, txn_date)` and the
  country tables on `member_id` so the join prunes micro-partitions.

## 5. Running at "billions of records per day" (Snowflake)

The Rails app is the **control plane and demo**: it ingests files, runs the
same rules, and shows the results. At production volume the heavy lifting
must happen inside the warehouse, set-based, which is what
`warehouse/snowflake/*.sql` implements:

| Concern | Approach |
|---------|----------|
| Ingest | Files land in cloud storage → external stage → **Snowpipe** `COPY INTO` the raw tables (pipe-delimited file format, all VARCHAR; JSON into a `VARIANT` column). `METADATA$FILENAME` / `METADATA$FILE_ROW_NUMBER` give lineage for free. |
| Incremental processing | **Streams** on the raw tables + **Tasks** (DAG): raw → staging → DQ → country split → redemptions. Only new rows are processed. |
| Typing / validation | `TRY_TO_DATE` / `TRY_TO_NUMBER` never fail a load; DQ rules are `INSERT … SELECT` over the stream, one pass per rule family. |
| Latest record wins | `QUALIFY ROW_NUMBER() OVER (PARTITION BY member_key ORDER BY …) = 1`, then `MERGE` into each country table and `DELETE` the moved keys from the others — in one transaction. |
| JSON | `LATERAL FLATTEN(input => raw:redemptions)` straight from `VARIANT`; `MERGE` on `txn_id`. |
| Performance | Clustering keys on `member_id`; country tables are small subsets so `MERGE` is cheap; warehouse sized per task; multi-cluster for the ingest peak. |
| Operability | Every batch is a row in `load_batches` with counts at every layer (row-count reconciliation), so a bad file is detected, quarantined and replayable. |

## 6. Application structure

```
backend/   Rails API (Postgres)
  app/services/ingestion/   parsers + per-source adapters → canonical rows
  app/services/quality/     validation rules (pure Ruby, no DB)
  app/services/pipeline/    staging loader, country splitter (set-based SQL)
  app/services/redemptions/ JSON flattener + loader
frontend/  React (Vite) dashboard: upload, batches, DQ issues, country tables,
           member profile + redemptions
warehouse/snowflake/  production SQL deliverables
```

Domain logic (parsing, dates, rules) is plain Ruby with no Rails dependency,
so it is fast to unit-test and could be lifted into a Snowpark/Python UDF or
a different runner unchanged.
