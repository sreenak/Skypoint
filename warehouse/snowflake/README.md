# Snowflake

| File | Purpose |
|---|---|
| `00_run_everything.sql` | **Start here.** One script that runs the whole pipeline on a fresh account (generated — see below) |
| `01_ddl.sql` | Schemas, file formats, reference data, raw / staging / country / redemption / DQ tables |
| `02_load_landing.sql` | `COPY INTO` the raw tables from a stage, with file-name lineage |
| `03_load_staging.sql` | Typed staging load + **Age** and **Stale_Member** |
| `04_data_validations.sql` | Batch- and record-level data-quality rules, `dq_status` |
| `05_country_split.sql` | "Latest record wins" split into per-country tables (stored procedure) + invariant checks |
| `06_redemptions.sql` | Flatten the JSON feed, validate, `MERGE` on `txn_id`, join back to members |
| `07_orchestration.sql` | Production wiring sketch: Snowpipe → streams → task DAG |

## Run it on a trial account

1. Snowsight → **Workspaces** (or **Create**) → **SQL File**
2. Paste the whole of `00_run_everything.sql`
3. **Run All** (Cmd/Ctrl + Shift + Enter)

It recreates the `SKYPOINTS` database, loads day 1 and day 2 of the sample
data, runs 01 → 03 → 04 → 05 → 06 for each day, and ends with a self-check
table where every row should read `PASS`.

Verified on a Snowflake trial account (December 2026): 15 of 15 checks pass.

![Self-check result](../../docs/screenshots/snowflake-self-check.png)

`00_run_everything.sql` is generated from the numbered scripts and
`sample_data/` so it never drifts from them:

```bash
python3 scripts/build_snowflake_demo.py
```

For the demo it uses an internal stage and writes the sample files into the
landing tables with `INSERT … SELECT` (the same columns `COPY INTO` produces),
so no file upload is needed.
