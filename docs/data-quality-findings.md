# Data quality findings (sample data review)

Before writing any pipeline code I profiled every sample provided — the design
document's flat file, its "intermediate/staging" table, the JSON redemption
feed and the three country extracts (`AUS`, `IND`, `USA`). Each finding below
maps to a concrete validation rule (`rule_code`) that the pipeline enforces.
Severity `ERROR` = record is quarantined (kept in staging, never reaches a
country table). `WARN` = record is loaded but the issue is logged.

## 1. Design document (spec) vs. sample file

| # | Finding | Evidence | Rule / decision |
|---|---------|----------|-----------------|
| 1.1 | Record layout lists **11 columns incl. `Post Code`**, header + detail records carry **10** (no Post Code). | Spec table pos. 9 vs. `|H|...|Country|DOB|Is_Active` | Parser maps columns **by header name**, not position. Missing optional spec columns → batch-level `SPEC_COLUMN_MISSING` (WARN). Unknown extra columns → `UNEXPECTED_COLUMN` (WARN). |
| 1.2 | **`Member Name` is flagged as the key column**, `Member ID` is not. Names are not unique in any real population. | Spec table | `member_id` is used as the business key (`member_key`). Name uniqueness is still *reported* (`DUPLICATE_NAME`, WARN) so the spec's intent is visible. Called out as an open question for the business. |
| 1.3 | **Member IDs have inconsistent lengths** (`223457` vs `22345`, `2256`). Field is VARCHAR(18). | Nora, Jacob | `MEMBER_ID_FORMAT` (WARN) when not all-digits or length differs from the batch's dominant length — likely truncation upstream. IDs are kept as strings (never cast to int) to protect leading zeros. |
| 1.4 | **Country codes are not standardised**: `USA`, `IND`, `CAN` (ISO-3) next to `AU` (ISO-2) and `PHIL` (free text). | Jacob, Mateo | Reference table `countries` with aliases (`AU→AUS`, `PHIL→PHL`, `IN→IND`, `US→USA` …). Alias hit → `COUNTRY_ALIAS_NORMALISED` (WARN). No match → `UNKNOWN_COUNTRY` (ERROR — cannot be routed). |
| 1.5 | **DOB lost its leading zero** in the staging table: `03051985` → `3051985`. Someone cast the date to a number. | Spec "intermediate tables" | Raw/landing columns are **all VARCHAR**. Typing happens only in staging with explicit formats. A 7-digit DOB is parsed by the "unpadded date" rule (see 3.2). |
| 1.6 | Staging table **drops Agent_Name** for 4 of 5 rows and the column header says `County` instead of `Country`. | Spec "intermediate tables" | Staging is loaded by column name from the landing table, so shifted/missing values can't happen silently; row-level reconciliation check `ROW_COUNT_RECONCILIATION` (landing count = staging count per batch). |
| 1.7 | **DOB uses `MMDDYYYY`** but every other date is `YYYYMMDD`. | `03051985` vs `20101012` | Per-column date formats are configuration, not guesswork. |
| 1.8 | No trailer record → no way to prove the file arrived complete. | — | Recommended to the source team: add `|T|<record_count>|`. Parser already validates a trailer if one is present (`TRAILER_COUNT_MISMATCH`, ERROR on the batch). |
| 1.9 | Spec says **billions of records per day** across two feeds. | — | Drives architecture: set-based SQL in the warehouse, no row-by-row logic; see `docs/design.md`. |

## 2. JSON redemption feed

| # | Finding | Rule / decision |
|---|---------|-----------------|
| 2.1 | Nested array `redemptions[]` → must be exploded to one row per transaction. | `LATERAL FLATTEN` (Snowflake) / `jsonb_array_elements` (Postgres). |
| 2.2 | `RX10092` is `PENDING`; the next day's feed can resend it as `COMPLETED`. | `txn_id` is the key; **latest `feed_date` wins** (upsert). |
| 2.3 | A member can have an **empty `redemptions` array**. | Not an error — produces zero rows; counted in feed stats. |
| 2.4 | `member_id` in the feed may not exist in the profile data (orphan). | `ORPHAN_REDEMPTION` (WARN) — kept, because profile data may arrive later (late-arriving dimension). |
| 2.5 | Business sanity: `miles_redeemed` must be > 0; `status` ∈ {COMPLETED, PENDING, CANCELLED, REVERSED}; `txn_date` ≤ `feed_date`. | `INVALID_MILES` (ERROR), `INVALID_STATUS` (ERROR), `TXN_AFTER_FEED_DATE` (WARN). |

## 3. Country extracts (`AUS.csv`, `IND.csv`, `USA.csv`)

These three files look like legacy per-country extracts: **every one has a
different schema, date format and null convention.** The pipeline handles them
with one small *adapter* per source that maps them onto the canonical landing
layout, so everything downstream is identical.

| # | File | Finding | Rule / decision |
|---|------|---------|-----------------|
| 3.1 | AUS | DOB is the literal string **`NULL`**. | Null-token normalisation (`NULL`, `null`, `N/A`, empty) → SQL NULL. DOB is optional, so no error. |
| 3.2 | AUS | **`2021-13-13`** — month 13 does not exist. | `INVALID_DATE` (ERROR — enrollment date is mandatory). |
| 3.3 | USA | Dates are **un-padded `MDDYYYY`/`MMDDYYYY`**: `6152022`, `12282021`. | 8 digits → `MMDDYYYY`. 7 digits → try `M DD YYYY` and `MM D YYYY`. |
| 3.4 | USA | **`1052022` and `1152022` are genuinely ambiguous**: 1052022 = Jan 05 *or* Oct 5; 1152022 = Jan 15 *or* Nov 5. | If exactly one reading is a real date we take it; if **both** are valid we refuse to guess → `AMBIGUOUS_DATE` (ERROR). Silently picking one would corrupt Stale_Member and the "latest record wins" ordering. |
| 3.5 | USA | **No DOB column** → Age cannot be derived. | Age = NULL, `MISSING_OPTIONAL_COLUMN` noted at batch level. |
| 3.6 | IND | Dates are `M/D/YYYY`; has an extra **Individual/Corporate** flag not in the spec. | Mapped to `member_type` (I/C), kept as an extension column. |
| 3.7 | IND | Sameer, DOB **1952** → age 70+. Plausible but worth a range check. | `AGE_OUT_OF_RANGE`: < 0 or > 120 ERROR, > 100 WARN. |
| 3.8 | ALL | `Unique ID` / `ID` is a **per-file row number** (1, 2, 3 in every file) — it is *not* a global member ID. | Stored as `source_record_id`. With no global ID the adapter falls back to the spec's declared key column (**normalised member name**) as `member_key`, recorded as `key_strategy = 'NAME'`. |
| 3.9 | AUS + USA | **`Mike` appears in both AUS and USA** — a member who moved countries. | Exactly the "latest record wins" case: AUS flight 2022-08-01 is newer than USA 2021-12-30, so Mike lands in the Australia table only. |
| 3.10 | ALL | No `Country` column — country is implied by the file. | Adapter stamps country from the source config. |
| 3.11 | — | Flight date earlier than enrollment, future dates, dates far in the past. | `FLIGHT_BEFORE_ENROLLMENT` (WARN), `FUTURE_DATE` (ERROR for DOB/enrollment, WARN for flight). |

## 4. Rules that come straight from the spec's record layout

| Rule | Severity | Source |
|------|----------|--------|
| `MANDATORY_MISSING` | ERROR | Mandatory = Y: Member Name, Member ID, Enrollment Date |
| `LENGTH_EXCEEDED` | ERROR | Field Length column (e.g. Tier Code 5, State 5) |
| `INVALID_DATE` | ERROR / WARN | DATE data type (ERROR when mandatory) |
| `DUPLICATE_KEY_IN_BATCH` | WARN (identical copies: first kept, rest marked `DUPLICATE`) / ERROR (same key, different values in one file: no way to know which is right, all copies rejected) | Key-column uniqueness |
| `INVALID_TIER` | WARN | Tier reference: PLT, GLD, SLV |
| `INVALID_ACTIVE_FLAG` | WARN | Active Member CHAR(1) ∈ {A, I} |
| `POST_CODE_NOT_NUMERIC` | WARN | Post Code INT(5) |
