-- =============================================================================
-- SkyPoints — 02_load_landing.sql
-- Source files -> RAW landing tables. Pure copy: no typing, no filtering.
-- In production these COPY statements are wrapped in Snowpipes (07_orchestration.sql);
-- here they are shown as one-off loads for a single batch.
--
-- File name spec (agreed with the source team):
--   SKYPOINTS_MEMBERS_<YYYYMMDD>_<HHMMSS>.txt
--   SKYPOINTS_REDEMPTIONS_<YYYYMMDD>.json
-- =============================================================================

-- 1. Register the batch (the loader does this per file; one shown for clarity)
INSERT INTO RAW.LOAD_BATCHES (feed_type, source_system, file_name, file_date)
SELECT 'MEMBER_PROFILE', 'SKYPOINTS_SPEC',
       'members/SKYPOINTS_MEMBERS_20240115_093000.txt',
       TO_DATE('20240115', 'YYYYMMDD');

SET BATCH_ID = (SELECT MAX(load_batch_id) FROM RAW.LOAD_BATCHES
                WHERE file_name = 'members/SKYPOINTS_MEMBERS_20240115_093000.txt');

-- 2. Member profile flat file. Positional: $1 is the empty field before the
--    leading pipe, $2 is the record type (H/D/T). The header record is landed
--    too so its layout can be validated against the spec (04_data_validations.sql).
COPY INTO RAW.MEMBER_PROFILE_LANDING (
    load_batch_id, file_name, file_date, line_no, record_type,
    member_name, member_id, enrollment_date, last_flight_date, tier_code,
    agent_name, state, country, date_of_birth, is_active, source_system)
FROM (
  SELECT
    $BATCH_ID,
    METADATA$FILENAME,
    TRY_TO_DATE(REGEXP_SUBSTR(METADATA$FILENAME, '_([0-9]{8})_', 1, 1, 'e', 1), 'YYYYMMDD'),
    METADATA$FILE_ROW_NUMBER,
    $2,  $3,  $4,  $5,  $6,  $7,  $8,  $9,  $10, $11, $12,
    'SKYPOINTS_SPEC'
  FROM @RAW.SKYPOINTS_INBOUND/members/
)
FILES = ('SKYPOINTS_MEMBERS_20240115_093000.txt')
FILE_FORMAT = (FORMAT_NAME = 'RAW.FF_MEMBER_PIPE')
ON_ERROR = 'CONTINUE';   -- unparseable lines are reported by VALIDATE() and logged, the file still loads

-- NOTE on Post Code: the record layout lists it at position 9 but neither the
-- header nor the sample detail records carry it. If the source starts sending
-- it, the column list above shifts — which is why the header record is
-- validated (HEADER_LAYOUT_MISMATCH) before staging runs.

-- 3. Redemption JSON feed — one landing row per member object.
INSERT INTO RAW.LOAD_BATCHES (feed_type, source_system, file_name, file_date)
SELECT 'REDEMPTION', 'PARTNER_FEED', 'redemptions/SKYPOINTS_REDEMPTIONS_20240115.json',
       TO_DATE('20240115', 'YYYYMMDD');

SET RDM_BATCH_ID = (SELECT MAX(load_batch_id) FROM RAW.LOAD_BATCHES
                    WHERE file_name = 'redemptions/SKYPOINTS_REDEMPTIONS_20240115.json');

COPY INTO RAW.REDEMPTION_FEED_LANDING (load_batch_id, file_name, line_no, payload)
FROM (
  SELECT $RDM_BATCH_ID, METADATA$FILENAME, METADATA$FILE_ROW_NUMBER, $1
  FROM @RAW.SKYPOINTS_INBOUND/redemptions/
)
FILES = ('SKYPOINTS_REDEMPTIONS_20240115.json')
FILE_FORMAT = (FORMAT_NAME = 'RAW.FF_REDEMPTION_JSON');

-- 4. Record landed counts for reconciliation
UPDATE RAW.LOAD_BATCHES b
SET landed_rows = (SELECT COUNT(*) FROM RAW.MEMBER_PROFILE_LANDING l
                   WHERE l.load_batch_id = b.load_batch_id AND l.record_type = 'D')
WHERE b.load_batch_id = $BATCH_ID;
