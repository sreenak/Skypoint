#!/usr/bin/env python3
"""Builds warehouse/snowflake/00_run_everything.sql — a single script that runs
the whole pipeline on a fresh Snowflake account with one "Run All".

It is GENERATED from 01–06 and sample_data/, so it never drifts from them:
    python3 scripts/build_snowflake_demo.py

Differences from the production scripts, all for a zero-setup demo:
  * an internal stage instead of the S3 placeholder;
  * sample files are written into the landing tables with INSERT ... SELECT
    (same columns COPY INTO would produce) instead of uploading files;
  * AS_OF_DATE is pinned to 2024-01-20 so results match the docs and tests;
  * a final self-check query compares the outcome with the expected results.
"""
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SQL = ROOT / "warehouse" / "snowflake"
DATA = ROOT / "sample_data"
OUT = SQL / "00_run_everything.sql"
AS_OF = "2024-01-20"


def read(name: str) -> str:
    return (SQL / name).read_text()


def sql_str(value: str) -> str:
    return "'" + value.replace("'", "''") + "'"


def ddl() -> str:
    text = read("01_ddl.sql")
    start = text.index("CREATE STAGE IF NOT EXISTS RAW.SKYPOINTS_INBOUND")
    end = text.index(";", start) + 1
    return text[:start] + "CREATE STAGE IF NOT EXISTS RAW.SKYPOINTS_INBOUND;  -- internal stage for the demo" + text[end:]


def staging() -> str:
    text = read("03_load_staging.sql")
    return text.replace("SET AS_OF_DATE = CURRENT_DATE();", f"-- AS_OF_DATE is set once at the top ({AS_OF})")


def land_members(path: Path) -> str:
    """Equivalent of 02's COPY INTO for one pipe-delimited member file."""
    stage_name = f"members/{path.name}"
    file_date = path.name.split("_")[2]  # SKYPOINTS_MEMBERS_<YYYYMMDD>_<HHMMSS>.txt
    rows = ",\n  ".join(
        f"({n}, {sql_str(line)})"
        for n, line in enumerate(path.read_text().splitlines(), start=1)
        if line.strip()
    )
    # SPLIT_PART index = COPY's $n: part 1 is the empty field before the leading pipe
    part = lambda n: f"NULLIF(NULLIF(TRIM(SPLIT_PART(v.line, '|', {n})), ''), 'NULL')"
    return f"""
-- ---------------------------------------------------------------------------
-- Land {path.name}
-- (same result as 02_load_landing.sql's COPY INTO, without uploading the file)
-- ---------------------------------------------------------------------------
INSERT INTO RAW.LOAD_BATCHES (feed_type, source_system, file_name, file_date)
SELECT 'MEMBER_PROFILE', 'SKYPOINTS_SPEC', '{stage_name}', TO_DATE('{file_date}', 'YYYYMMDD');

SET BATCH_ID = (SELECT MAX(load_batch_id) FROM RAW.LOAD_BATCHES WHERE file_name = '{stage_name}');

INSERT INTO RAW.MEMBER_PROFILE_LANDING (
    load_batch_id, file_name, file_date, line_no, record_type,
    member_name, member_id, enrollment_date, last_flight_date, tier_code,
    agent_name, state, country, date_of_birth, is_active, source_system)
SELECT
  $BATCH_ID, '{stage_name}', TO_DATE('{file_date}', 'YYYYMMDD'), v.line_no,
  {part(2)}, {part(3)}, {part(4)}, {part(5)}, {part(6)}, {part(7)},
  {part(8)}, {part(9)}, {part(10)}, {part(11)}, {part(12)},
  'SKYPOINTS_SPEC'
FROM VALUES
  {rows}
AS v(line_no, line);

UPDATE RAW.LOAD_BATCHES b
SET landed_rows = (SELECT COUNT(*) FROM RAW.MEMBER_PROFILE_LANDING l
                   WHERE l.load_batch_id = b.load_batch_id AND l.record_type = 'D')
WHERE b.load_batch_id = $BATCH_ID;
"""


def land_redemptions(path: Path) -> str:
    """Equivalent of 02's COPY INTO with STRIP_OUTER_ARRAY = TRUE."""
    stage_name = f"redemptions/{path.name}"
    payload = path.read_text().strip()
    if not payload.startswith("["):
        payload = f"[{payload}]"
    return f"""
-- ---------------------------------------------------------------------------
-- Land {path.name} (one landing row per member object)
-- ---------------------------------------------------------------------------
INSERT INTO RAW.LOAD_BATCHES (feed_type, source_system, file_name, file_date)
SELECT 'REDEMPTION', 'PARTNER_FEED', '{stage_name}',
       TO_DATE('{path.stem.split('_')[2]}', 'YYYYMMDD');

SET RDM_BATCH_ID = (SELECT MAX(load_batch_id) FROM RAW.LOAD_BATCHES WHERE file_name = '{stage_name}');

INSERT INTO RAW.REDEMPTION_FEED_LANDING (load_batch_id, file_name, line_no, payload)
SELECT $RDM_BATCH_ID, '{stage_name}', f.index + 1, f.value
FROM TABLE(FLATTEN(input => PARSE_JSON($${payload}$$))) f;
"""


def banner(title: str) -> str:
    line = "=" * 77
    return f"\n-- {line}\n-- {title}\n-- {line}\n"


SELF_CHECK = """
-- ---------------------------------------------------------------------------
-- Self-check: every row should say PASS. This is the result Run All shows.
-- ---------------------------------------------------------------------------
SELECT check_name, expected, actual, IFF(expected = actual, 'PASS', 'FAIL') AS result
FROM (
  SELECT 'Members in country tables after day 2' AS check_name, '5' AS expected,
         (SELECT COUNT(*) FROM CORE.MEMBERS_CURRENT)::VARCHAR AS actual
  UNION ALL SELECT 'No member in two country tables', '0',
         (SELECT COUNT(*) FROM (SELECT member_key FROM CORE.MEMBERS_CURRENT GROUP BY 1 HAVING COUNT(*) > 1))::VARCHAR
  UNION ALL SELECT 'Ravi moved India -> USA (in TABLE_USA)', '1',
         (SELECT COUNT(*) FROM CORE.TABLE_USA WHERE member_id = '223458')::VARCHAR
  UNION ALL SELECT 'Ravi no longer in TABLE_INDIA', '0',
         (SELECT COUNT(*) FROM CORE.TABLE_INDIA WHERE member_id = '223458')::VARCHAR
  UNION ALL SELECT 'AU normalised: Jacob in TABLE_AUSTRALIA', '1',
         (SELECT COUNT(*) FROM CORE.TABLE_AUSTRALIA WHERE member_id = '2256')::VARCHAR
  UNION ALL SELECT 'PHIL normalised: Mateo in TABLE_PHILIPPINES', '1',
         (SELECT COUNT(*) FROM CORE.TABLE_PHILIPPINES WHERE member_id = '223459')::VARCHAR
  UNION ALL SELECT 'Age derived: Elena (DOB 1985-03-05)', '38',
         (SELECT age FROM CORE.TABLE_USA WHERE member_id = '223457')::VARCHAR
  UNION ALL SELECT 'Stale: Elena (last flight 2012)', 'true',
         (SELECT stale_member FROM CORE.TABLE_USA WHERE member_id = '223457')::VARCHAR
  UNION ALL SELECT 'Not stale: Ravi (last flight 2024-01-10)', 'false',
         (SELECT stale_member FROM CORE.TABLE_USA WHERE member_id = '223458')::VARCHAR
  UNION ALL SELECT 'Day 2 rows rejected', '4',
         (SELECT COUNT(*) FROM STAGING.STG_MEMBER_PROFILE s JOIN RAW.LOAD_BATCHES b USING (load_batch_id)
          WHERE b.file_name LIKE '%20240116%' AND s.dq_status = 'REJECTED')::VARCHAR
  UNION ALL SELECT 'Day 2 identical duplicate skipped', '1',
         (SELECT COUNT(*) FROM STAGING.STG_MEMBER_PROFILE s JOIN RAW.LOAD_BATCHES b USING (load_batch_id)
          WHERE b.file_name LIKE '%20240116%' AND s.dq_status = 'DUPLICATE')::VARCHAR
  UNION ALL SELECT 'Truncated member ids flagged (22345, 2256)', '2',
         (SELECT COUNT(DISTINCT record_key) FROM DQ.DQ_ISSUES WHERE rule_code = 'MEMBER_ID_FORMAT')::VARCHAR
  UNION ALL SELECT 'Redemptions loaded (RX10094 rejected)', '3',
         (SELECT COUNT(*) FROM CORE.REDEMPTIONS)::VARCHAR
  UNION ALL SELECT 'RX10092 updated PENDING -> COMPLETED', 'COMPLETED',
         (SELECT status FROM CORE.REDEMPTIONS WHERE txn_id = 'RX10092')
  UNION ALL SELECT 'Join back: miles completed for Elena', '17000',
         (SELECT miles_redeemed_completed FROM CORE.V_MEMBER_REDEMPTION_SUMMARY WHERE member_id = '223457')::VARCHAR
)
ORDER BY result, check_name;
"""


def build() -> str:
    day1, day2 = DATA / "day1", DATA / "day2"
    parts = [
        f"""-- =============================================================================
-- SkyPoints — 00_run_everything.sql   (GENERATED by scripts/build_snowflake_demo.py — do not edit)
--
-- Runs the whole pipeline on a fresh Snowflake account:
--   1. Open Snowsight -> + -> SQL Worksheet
--   2. Paste this whole file
--   3. Run All (Cmd/Ctrl + Shift + Enter)
-- The last result is a self-check table: every row should say PASS.
--
-- It creates (and replaces) the database SKYPOINTS, loads day 1 and day 2 of the
-- sample data, and runs 01_ddl -> 03_load_staging -> 04_data_validations ->
-- 05_country_split -> 06_redemptions for each day.
-- =============================================================================

USE ROLE ACCOUNTADMIN;
USE WAREHOUSE COMPUTE_WH;
CREATE OR REPLACE DATABASE SKYPOINTS;   -- clean slate on every run

SET AS_OF_DATE = '{AS_OF}'::DATE;        -- reference date for Age and Stale_Member
""",
        banner("01  DDL"), ddl(),
        banner("DAY 1 — 2024-01-15"),
        land_members(day1 / "SKYPOINTS_MEMBERS_20240115_093000.txt"),
        banner("03  Staging load (Age, Stale_Member)"), staging(),
        banner("04  Data validations"), read("04_data_validations.sql"),
        banner("05  Country split (latest record wins)"), read("05_country_split.sql"),
        "\nCALL CORE.SPLIT_MEMBERS_BY_COUNTRY($BATCH_ID);\n",
        land_redemptions(day1 / "SKYPOINTS_REDEMPTIONS_20240115.json"),
        banner("06  Redemptions: flatten, validate, merge, join"), read("06_redemptions.sql"),
        banner("DAY 2 — 2024-01-16 (Ravi moves IND -> USA, duplicates, bad rows, PENDING -> COMPLETED)"),
        land_members(day2 / "SKYPOINTS_MEMBERS_20240116_093000.txt"),
        banner("03  Staging load"), staging(),
        banner("04  Data validations"), read("04_data_validations.sql"),
        "\nCALL CORE.SPLIT_MEMBERS_BY_COUNTRY($BATCH_ID);\n",
        land_redemptions(day2 / "SKYPOINTS_REDEMPTIONS_20240116.json"),
        banner("06  Redemptions"), read("06_redemptions.sql"),
        banner("RESULT"), SELF_CHECK,
    ]
    return "".join(parts)


if __name__ == "__main__":
    OUT.write_text(build())
    print(f"wrote {OUT.relative_to(ROOT)} ({OUT.read_text().count(chr(10))} lines)")
