-- =============================================================================
-- SkyPoints — 06_redemptions.sql
-- Semi-structured JSON redemption feed -> flattened CORE.REDEMPTIONS,
-- validations, and the join back to member profiles.
--
-- Landing row (one per member object, STRIP_OUTER_ARRAY = TRUE):
--   { "member_id": "223457", "feed_date": "20240115",
--     "redemptions": [ { "txn_id": "RX10091", "txn_date": "20240110",
--                        "partner": "AeroLink", "miles_redeemed": 12000,
--                        "status": "COMPLETED" }, ... ] }
-- =============================================================================

-- SET RDM_BATCH_ID = <load_batch_id>;

-- -----------------------------------------------------------------------------
-- 1. Flatten: one row per transaction. OUTER => TRUE keeps members with an
--    empty redemptions array visible for feed statistics (txn_id is NULL).
-- -----------------------------------------------------------------------------
CREATE OR REPLACE VIEW STAGING.V_REDEMPTIONS_FLAT AS
SELECT
  l.load_batch_id,
  l.file_name,
  l.line_no,
  r.index                                            AS txn_index,
  NULLIF(TRIM(l.payload:member_id::STRING), '')      AS member_id,
  TRY_TO_DATE(l.payload:feed_date::STRING, 'YYYYMMDD') AS feed_date,
  r.value:txn_id::STRING                             AS txn_id,
  TRY_TO_DATE(r.value:txn_date::STRING, 'YYYYMMDD')  AS txn_date,
  r.value:txn_date::STRING                           AS txn_date_raw,
  r.value:partner::STRING                            AS partner,
  TRY_TO_NUMBER(r.value:miles_redeemed::STRING)      AS miles_redeemed,
  r.value:miles_redeemed::STRING                     AS miles_redeemed_raw,
  UPPER(r.value:status::STRING)                      AS status
FROM RAW.REDEMPTION_FEED_LANDING l,
     LATERAL FLATTEN(input => l.payload:redemptions, OUTER => TRUE) r;

-- -----------------------------------------------------------------------------
-- 2. Validations (one pass)
-- -----------------------------------------------------------------------------
INSERT ALL
  WHEN member_id IS NULL THEN
    INTO DQ.DQ_ISSUES (load_batch_id, feed_type, line_no, record_key, column_name, rule_code, severity, message)
    VALUES (load_batch_id, 'REDEMPTION', line_no, txn_id, 'member_id', 'MANDATORY_MISSING', 'ERROR', 'member_id is mandatory')
  WHEN feed_date IS NULL THEN
    INTO DQ.DQ_ISSUES (load_batch_id, feed_type, line_no, record_key, column_name, rule_code, severity, message)
    VALUES (load_batch_id, 'REDEMPTION', line_no, txn_id, 'feed_date', 'INVALID_DATE', 'ERROR', 'feed_date must be YYYYMMDD')
  WHEN txn_index IS NOT NULL AND txn_id IS NULL THEN
    INTO DQ.DQ_ISSUES (load_batch_id, feed_type, line_no, record_key, column_name, rule_code, severity, message)
    VALUES (load_batch_id, 'REDEMPTION', line_no, member_id, 'txn_id', 'MANDATORY_MISSING', 'ERROR', 'txn_id is mandatory')
  WHEN txn_id IS NOT NULL AND txn_date IS NULL THEN
    INTO DQ.DQ_ISSUES (load_batch_id, feed_type, line_no, record_key, column_name, column_value, rule_code, severity, message)
    VALUES (load_batch_id, 'REDEMPTION', line_no, txn_id, 'txn_date', txn_date_raw, 'INVALID_DATE', 'ERROR', 'txn_date must be YYYYMMDD')
  WHEN txn_date > feed_date THEN
    INTO DQ.DQ_ISSUES (load_batch_id, feed_type, line_no, record_key, column_name, column_value, rule_code, severity, message)
    VALUES (load_batch_id, 'REDEMPTION', line_no, txn_id, 'txn_date', txn_date_raw, 'TXN_AFTER_FEED_DATE', 'WARN', 'Transaction dated after the feed date')
  WHEN txn_id IS NOT NULL AND (miles_redeemed IS NULL OR miles_redeemed <= 0) THEN
    INTO DQ.DQ_ISSUES (load_batch_id, feed_type, line_no, record_key, column_name, column_value, rule_code, severity, message)
    VALUES (load_batch_id, 'REDEMPTION', line_no, txn_id, 'miles_redeemed', miles_redeemed_raw, 'INVALID_MILES', 'ERROR', 'miles_redeemed must be a positive integer')
  WHEN txn_id IS NOT NULL AND (status IS NULL OR status NOT IN ('COMPLETED', 'PENDING', 'CANCELLED', 'REVERSED')) THEN
    INTO DQ.DQ_ISSUES (load_batch_id, feed_type, line_no, record_key, column_name, column_value, rule_code, severity, message)
    VALUES (load_batch_id, 'REDEMPTION', line_no, txn_id, 'status', status, 'INVALID_STATUS', 'ERROR', 'Unknown status')
  WHEN txn_copies > 1 THEN
    INTO DQ.DQ_ISSUES (load_batch_id, feed_type, line_no, record_key, column_name, rule_code, severity, message)
    VALUES (load_batch_id, 'REDEMPTION', line_no, txn_id, 'txn_id', 'DUPLICATE_KEY_IN_BATCH', 'WARN', 'txn_id appears more than once in the feed')
  WHEN txn_id IS NOT NULL AND member_known = FALSE THEN
    INTO DQ.DQ_ISSUES (load_batch_id, feed_type, line_no, record_key, column_name, column_value, rule_code, severity, message)
    VALUES (load_batch_id, 'REDEMPTION', line_no, txn_id, 'member_id', member_id, 'ORPHAN_REDEMPTION', 'WARN', 'No member profile for this member_id (yet)')
SELECT f.*,
       COUNT(f.txn_id) OVER (PARTITION BY f.txn_id) AS txn_copies,
       (m.member_id IS NOT NULL)                    AS member_known
FROM STAGING.V_REDEMPTIONS_FLAT f
LEFT JOIN (SELECT DISTINCT member_id FROM CORE.MEMBERS_CURRENT) m ON m.member_id = f.member_id
WHERE f.load_batch_id = $RDM_BATCH_ID;

-- -----------------------------------------------------------------------------
-- 3. Upsert. txn_id is the key; the newest feed_date wins, so a PENDING
--    transaction re-sent as COMPLETED next day is updated in place.
--    Rows that failed an ERROR rule are excluded.
-- -----------------------------------------------------------------------------
MERGE INTO CORE.REDEMPTIONS t
USING (
  SELECT f.*
  FROM STAGING.V_REDEMPTIONS_FLAT f
  WHERE f.load_batch_id = $RDM_BATCH_ID
    AND f.txn_id IS NOT NULL
    AND NOT EXISTS (SELECT 1 FROM DQ.DQ_ISSUES d
                    WHERE d.load_batch_id = f.load_batch_id AND d.feed_type = 'REDEMPTION'
                      AND d.record_key = f.txn_id AND d.severity = 'ERROR')
  QUALIFY ROW_NUMBER() OVER (PARTITION BY f.txn_id ORDER BY f.feed_date DESC, f.line_no DESC, f.txn_index DESC) = 1
) s
ON t.txn_id = s.txn_id
WHEN MATCHED AND s.feed_date >= t.feed_date THEN UPDATE SET
  member_id = s.member_id, txn_date = s.txn_date, partner = s.partner,
  miles_redeemed = s.miles_redeemed, status = s.status, feed_date = s.feed_date,
  load_batch_id = s.load_batch_id, file_name = s.file_name, updated_at = CURRENT_TIMESTAMP()
WHEN NOT MATCHED THEN INSERT
  (txn_id, member_id, txn_date, partner, miles_redeemed, status, feed_date, load_batch_id, file_name)
  VALUES (s.txn_id, s.member_id, s.txn_date, s.partner, s.miles_redeemed, s.status, s.feed_date, s.load_batch_id, s.file_name);

-- -----------------------------------------------------------------------------
-- 4. Joining redemptions back to the member profile
-- -----------------------------------------------------------------------------
-- A member lives in exactly one country table, so CORE.MEMBERS_CURRENT
-- (UNION ALL of the country tables) is the single join target, on member_id.
-- Both sides are clustered on member_id, so the join prunes micro-partitions.

CREATE OR REPLACE VIEW CORE.V_MEMBER_REDEMPTION_SUMMARY AS
SELECT
  m.member_id,
  m.member_name,
  m.country_code,
  m.tier_code,
  m.stale_member,
  COUNT(r.txn_id)                                                   AS txn_count,
  COALESCE(SUM(IFF(r.status = 'COMPLETED', r.miles_redeemed, 0)), 0) AS miles_redeemed_completed,
  COALESCE(SUM(IFF(r.status = 'PENDING',   r.miles_redeemed, 0)), 0) AS miles_redeemed_pending,
  MAX(r.txn_date)                                                   AS last_redemption_date
FROM CORE.MEMBERS_CURRENT m
LEFT JOIN CORE.REDEMPTIONS r ON r.member_id = m.member_id   -- LEFT: members with no redemptions still listed
GROUP BY 1, 2, 3, 4, 5;

-- Orphans: redemptions whose member has no profile (re-run after every profile load;
-- profiles may arrive later than the partner feed).
SELECT r.*
FROM CORE.REDEMPTIONS r
LEFT JOIN CORE.MEMBERS_CURRENT m ON m.member_id = r.member_id
WHERE m.member_id IS NULL;

-- Example business question: stale members who still redeemed miles in the last 90 days
SELECT m.member_id, m.member_name, m.country_code, SUM(r.miles_redeemed) AS miles
FROM CORE.MEMBERS_CURRENT m
JOIN CORE.REDEMPTIONS r ON r.member_id = m.member_id
WHERE m.stale_member AND r.status = 'COMPLETED'
  AND r.txn_date >= DATEADD('day', -90, CURRENT_DATE())
GROUP BY 1, 2, 3;
