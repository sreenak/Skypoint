# SkyPoints — member data pipeline

Incubyte Data Engineer assessment. A loyalty program receives a daily
**member profile flat file** and a **JSON redemption feed**; members must be
split into one table per country, with **"latest record wins"** when a member
moves country, and the data must be validated on the way in.

The solution has two halves:

| | What | Where |
|---|---|---|
| **Warehouse (production path)** | Snowflake SQL for every deliverable, set-based and stream/task driven for billions of rows/day — verified on a Snowflake account | [`warehouse/snowflake/`](warehouse/snowflake) |
| **Application (control plane + live demo)** | Rails API (Postgres) that runs the same pipeline end to end, plus a React dashboard to upload files and inspect every layer | [`backend/`](backend), [`frontend/`](frontend) |

![Overview](docs/screenshots/overview.png)

Start with [`docs/data-quality-findings.md`](docs/data-quality-findings.md) — I
profiled every sample before writing code, and most design decisions trace
back to something found there. [`docs/design.md`](docs/design.md) covers the
architecture and trade-offs.

---

## Deliverables map

| # | Deliverable | Snowflake | Application |
|---|---|---|---|
| 1 | DDL: raw/landing, staging, country targets | [`01_ddl.sql`](warehouse/snowflake/01_ddl.sql), [`02_load_landing.sql`](warehouse/snowflake/02_load_landing.sql) | [`backend/db/migrate/`](backend/db/migrate) |
| 2 | Staging load with **Age** and **Stale_Member** (> 90 days since flight) | [`03_load_staging.sql`](warehouse/snowflake/03_load_staging.sql) | [`Staging::Transformer`](backend/lib/skypoints/staging/transformer.rb) |
| 3 | Split into per-country tables, **latest record wins** | [`05_country_split.sql`](warehouse/snowflake/05_country_split.sql) (stored procedure) | [`Pipeline::CountrySplitter`](backend/app/services/pipeline/country_splitter.rb) |
| 4 | Flatten the JSON feed + join back to members | [`06_redemptions.sql`](warehouse/snowflake/06_redemptions.sql) | [`Redemptions::Flattener`](backend/lib/skypoints/redemptions/flattener.rb), [`RedemptionFeedLoader`](backend/app/services/pipeline/redemption_feed_loader.rb) |
| 5 | Data validations (mandatory, key uniqueness, sample-data issues) | [`04_data_validations.sql`](warehouse/snowflake/04_data_validations.sql) | [`Quality::RecordRules`](backend/lib/skypoints/quality/record_rules.rb), [`Quality::BatchRules`](backend/lib/skypoints/quality/batch_rules.rb) |
| 6 | Live demonstration | Orchestration: [`07_orchestration.sql`](warehouse/snowflake/07_orchestration.sql) | Dashboard + `bin/rails skypoints:demo` (see [Demo script](#demo-script)) |

## Architecture

```
 files ─► RAW / LANDING ─────► STAGING ─────────────────► COUNTRY TABLES
          all text, lossless   typed, normalised,         table_usa, table_india,
          file + line lineage  Age, Stale_Member,         table_australia, table_canada,
                               dq_status                  table_philippines
                                   │                      (one row per member overall)
                                   └─► DQ_ISSUES (one row per rule hit)

 JSON ──► RAW (VARIANT / jsonb) ─► REDEMPTIONS (1 row per txn_id) ─► join on member_id
```

* **Business key** is `member_id` (the spec marks *Member Name* as key — that
  can't hold for millions of members, so name collisions are reported instead).
  Legacy country extracts have no global id; they fall back to the normalised
  name and are marked `key_strategy = 'NAME'`.
* **Latest record wins** ordering: `file_date DESC, last_flight_date DESC NULLS LAST, load_batch_id DESC, line_no DESC`.
  The winner is recomputed from all staging history for the keys a batch
  touches, so re-runs and out-of-order files give the same result.
* **Never guess a date.** `1052022` is Jan 05 *or* Oct 5 → rejected as `AMBIGUOUS_DATE`.
* **Age / Stale_Member** are computed against an explicit `as_of_date` so
  historical re-runs are reproducible.
* Domain logic (parsing, dates, rules) is **plain Ruby with no Rails
  dependency** in [`backend/lib/skypoints`](backend/lib/skypoints); Rails only persists and orchestrates.

## What the sample data surfaced

A few highlights (full list with rule codes in the findings doc):

* Spec layout lists **Post Code**; the file doesn't send it → parse by header name, not position.
* Spec's own staging table turned DOB `03051985` into `3051985` → landing is all text.
* Country codes `AU`, `PHIL` next to `USA`, `IND` → alias table, unknown countries rejected.
* Member IDs `22345`, `2256` among 6-digit IDs → flagged as likely truncation.
* AUS extract: literal `NULL` DOB, and `2021-13-13`.
* USA extract: un-padded `MDDYYYY` dates, two of them genuinely ambiguous.
* Every extract's `ID` is a per-file row number, not a member id.
* **Mike is in both AUS and USA** — the "moved country" case; he ends up only in `table_australia`.

## Running it

### Docker — one command (recommended)

Needs only Docker Desktop. From this folder:

```bash
docker compose up --build
```

Open **http://localhost:8080** and click **Load sample files** (as-of date `2024-01-20` for the demo).
The API is on :3000. `docker compose down -v` stops everything and deletes the database.

* Without `--build`, Compose pulls the published images `sreenakodoth/skypoints-backend` and
  `sreenakodoth/skypoints-frontend` from Docker Hub instead of building them.
* Live code reload while developing: `docker compose -f docker-compose.dev.yml up --build`
  (dashboard on :5173).
* Run the tests in containers: `docker compose -f docker-compose.dev.yml exec backend bin/rails test`.
* Publish new multi-arch images: `docker login && scripts/publish-images.sh sreenakodoth`.

> Snowflake is a cloud service and can't run in a container. To run the warehouse SQL, paste
> `warehouse/snowflake/00_run_everything.sql` into a Snowsight SQL file on a free trial and click
> Run All — see [`warehouse/snowflake/README.md`](warehouse/snowflake/README.md). Verified on a
> Snowflake trial account: all 15 self-checks pass.

### Without Docker

Prerequisites: Ruby 3.2+, Node 20+, PostgreSQL 14+.

```bash
# API  (http://localhost:3000)
cd backend
bundle install
bin/rails db:prepare          # creates DB, runs migrations + seeds
bin/rails server

# Dashboard  (http://localhost:5173, proxies /api to :3000)
cd frontend
npm install
npm run dev
```

DB connection defaults to `postgres/postgres@localhost:5432`; override with
`DB_HOST`, `DB_PORT`, `DB_USER`, `DB_PASSWORD` (or `DATABASE_URL` in production).

### Command line

```bash
bin/rails skypoints:demo                                    # reset + load all sample_data in order
bin/rails "skypoints:load[../sample_data/day1/SKYPOINTS_MEMBERS_20240115_093000.txt,2024-01-20]"
```

### API

| Method | Path | |
|---|---|---|
| `POST` | `/api/loads` | multipart `file` (+ optional `as_of_date`); format auto-detected. `409` if the same file was already loaded |
| `GET` | `/api/loads`, `/api/loads/:id` | batches with counts at every layer |
| `GET` | `/api/countries`, `/api/countries/:code?q=&stale=` | per-country tables |
| `GET` | `/api/members/:key` | e.g. `ID:223458` — current profile, full record history, issues, redemptions |
| `GET` | `/api/issues?severity=&rule_code=&load_batch_id=` | data-quality log |
| `GET` | `/api/redemptions?status=&member_id=` | flattened redemptions |
| `GET` | `/api/summary` | dashboard numbers + the one-table-per-member invariant |
| `POST` | `/api/demo/reset`, `/api/demo/load_samples` | demo helpers (disabled in production unless `ENABLE_DEMO_ENDPOINTS=true`) |

## Tests

```bash
cd backend
ruby -Itest -e 'Dir["test/lib/**/*_test.rb"].each { |f| require_relative f }'   # domain only: no Rails, no DB
bin/rails test                                                                  # everything (needs Postgres)

cd frontend && npm test
```

* **54** domain tests — date parsing incl. ambiguity, parsers, every DQ rule, Age/Stale boundaries, JSON flattening.
* **17** service/request tests against Postgres — landing → staging → split, a member moving country,
  out-of-order files, duplicates, redemption upserts, the join back to members, API endpoints.
* **8** React component tests.

CI (`.github/workflows/ci.yml`) runs all three.

**Snowflake:** `warehouse/snowflake/00_run_everything.sql` ends with a 15-row self-check
(latest record wins, Age, Stale_Member, data-quality outcomes, redemption upsert and join).
Run on a Snowflake trial account, all 15 pass:

![Snowflake self-check](docs/screenshots/snowflake-self-check.png)

## Demo script

1. **Overview → Load sample files** (as-of date `2024-01-20`). Seven files load in order.
2. **Loads**: each file's counts per layer; click `SKYPOINTS_MEMBERS_20240116…` — duplicate Elena skipped,
   four rows rejected (missing name, month 13, DOB in 2030, country `CHN`), `moved = 1`.
3. **Country tables → United States → Ravi**: record history shows day 1 (IND) and day 2 (USA); the newer one won,
   and he is no longer in `table_india`. His redemption is joined on `member_id`.
4. **Australia → Mike**: two records (AUS and USA extracts); the later flight wins.
5. **Data quality → AMBIGUOUS_DATE**: John's `1052022`/`1152022` refused rather than guessed.
6. **Redemptions**: `RX10092` went PENDING → COMPLETED with the day-2 feed; `RX10094` (negative miles,
   unknown status, unknown member) never loaded.
7. Upload the same file twice → `409`.

## Production notes and next steps

* At volume, ingestion and transforms run in Snowflake (Snowpipe → streams → task DAG, single-pass
  `INSERT ALL` validations, clustering on `member_key`/`member_id`). The Rails app stays the control plane:
  batch status, DQ review, replay.
* Agree a trailer record (`|T|<count>|`) with the source team — the parser already validates it if present.
* Confirm with the business: Member ID as the key (vs. the spec's Member Name), and Stale_Member for members
  who have never flown (currently measured from enrollment).
* Nightly job to refresh Age/Stale_Member in the targets (SQL included in `05_country_split.sql`).

See [`docs/ai-usage.md`](docs/ai-usage.md) for how AI was used on this project.
