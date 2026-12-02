-- =============================================================================
-- SkyPoints — 07_orchestration.sql
-- Production wiring for "billions of records per day":
--   Snowpipe (auto-ingest) -> Streams -> Task DAG
-- Scripts 03–06 hold the logic; here they are wrapped in procedures that take
-- the batch id, and run incrementally off streams.
-- =============================================================================

-- 1. Auto-ingest: files dropped into cloud storage are copied as they arrive.
CREATE PIPE IF NOT EXISTS RAW.PIPE_MEMBER_PROFILE AUTO_INGEST = TRUE AS
COPY INTO RAW.MEMBER_PROFILE_LANDING (
    load_batch_id, file_name, file_date, line_no, record_type,
    member_name, member_id, enrollment_date, last_flight_date, tier_code,
    agent_name, state, country, date_of_birth, is_active, source_system)
FROM (
  SELECT
    -- deterministic batch id per file: hash of the file name (registered in LOAD_BATCHES by the task)
    ABS(HASH(METADATA$FILENAME)) % 1000000000000,
    METADATA$FILENAME,
    TRY_TO_DATE(REGEXP_SUBSTR(METADATA$FILENAME, '_([0-9]{8})_', 1, 1, 'e', 1), 'YYYYMMDD'),
    METADATA$FILE_ROW_NUMBER,
    $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12,
    'SKYPOINTS_SPEC'
  FROM @RAW.SKYPOINTS_INBOUND/members/
)
FILE_FORMAT = (FORMAT_NAME = 'RAW.FF_MEMBER_PIPE')
ON_ERROR = 'CONTINUE';

CREATE PIPE IF NOT EXISTS RAW.PIPE_REDEMPTIONS AUTO_INGEST = TRUE AS
COPY INTO RAW.REDEMPTION_FEED_LANDING (load_batch_id, file_name, line_no, payload)
FROM (
  SELECT ABS(HASH(METADATA$FILENAME)) % 1000000000000, METADATA$FILENAME, METADATA$FILE_ROW_NUMBER, $1
  FROM @RAW.SKYPOINTS_INBOUND/redemptions/
)
FILE_FORMAT = (FORMAT_NAME = 'RAW.FF_REDEMPTION_JSON');

-- 2. Change capture on landing
CREATE STREAM IF NOT EXISTS RAW.STRM_MEMBER_PROFILE ON TABLE RAW.MEMBER_PROFILE_LANDING APPEND_ONLY = TRUE;
CREATE STREAM IF NOT EXISTS RAW.STRM_REDEMPTIONS    ON TABLE RAW.REDEMPTION_FEED_LANDING APPEND_ONLY = TRUE;

-- 3. Task DAG (each procedure wraps the matching script for one batch id)
--    root: register new batches found in the stream, then for each batch:
--          stage (03) -> validate (04) -> split (05)
CREATE OR REPLACE TASK RAW.TSK_PROCESS_MEMBER_BATCHES
  WAREHOUSE = SKYPOINTS_ETL_WH
  SCHEDULE = '5 MINUTE'
  WHEN SYSTEM$STREAM_HAS_DATA('RAW.STRM_MEMBER_PROFILE')
AS
  CALL CORE.PROCESS_NEW_MEMBER_BATCHES();   -- loops new load_batch_ids: STAGE -> VALIDATE -> SPLIT_MEMBERS_BY_COUNTRY

CREATE OR REPLACE TASK RAW.TSK_PROCESS_REDEMPTIONS
  WAREHOUSE = SKYPOINTS_ETL_WH
  AFTER RAW.TSK_PROCESS_MEMBER_BATCHES       -- profiles first, so orphan checks see today's members
AS
  CALL CORE.PROCESS_NEW_REDEMPTION_BATCHES(); -- 06: validate -> MERGE

-- Nightly: refresh time-dependent derived columns (Age, Stale_Member) in targets
CREATE OR REPLACE TASK CORE.TSK_REFRESH_DERIVED
  WAREHOUSE = SKYPOINTS_ETL_WH
  SCHEDULE = 'USING CRON 30 0 * * * UTC'
AS
  CALL CORE.REFRESH_DERIVED_COLUMNS(CURRENT_DATE());

ALTER TASK RAW.TSK_PROCESS_REDEMPTIONS RESUME;
ALTER TASK RAW.TSK_PROCESS_MEMBER_BATCHES RESUME;
ALTER TASK CORE.TSK_REFRESH_DERIVED RESUME;

-- 4. Scale notes
--  * Warehouse: separate ETL warehouse (multi-cluster for the ingest peak) from BI.
--  * Clustering: STG on member_key, CORE tables on member_key, REDEMPTIONS on
--    (member_id, txn_date). The split procedure only touches keys in the batch,
--    so each MERGE/DELETE prunes to a tiny fraction of micro-partitions.
--  * Validations are single-pass (array of issues + FLATTEN); window functions are partitioned
--    by batch so they never scan history.
--  * Monitoring: RAW.LOAD_BATCHES (landed = staged, rejected %, status) +
--    DQ.DQ_ISSUES trend per rule_code; alert when rejected % exceeds a threshold.
