-- =============================================================================
-- SkyPoints — 04_data_validations.sql
-- Data-quality rules for one member-profile batch. Every violation becomes a
-- row in DQ.DQ_ISSUES; afterwards each staging row gets its dq_status:
--   REJECTED   at least one ERROR       -> never reaches a country table
--   DUPLICATE  identical extra copy     -> skipped, first copy is used
--   WARN       only warnings            -> loaded, issue logged
--   VALID      clean
-- Rule catalogue and rationale: docs/data-quality-findings.md
--
-- Record-level rules use a single multi-table INSERT ALL so the batch is
-- scanned once, regardless of how many rules there are (billions of rows/day).
-- =============================================================================

-- SET BATCH_ID = <load_batch_id>;   (set by the orchestrator)

-- -----------------------------------------------------------------------------
-- A. Batch-level (file) checks
-- -----------------------------------------------------------------------------

-- A1. Header record present and matches the agreed layout
INSERT INTO DQ.DQ_ISSUES (load_batch_id, feed_type, line_no, column_name, column_value, rule_code, severity, message)
SELECT $BATCH_ID, 'MEMBER_PROFILE', NULL /* batch-level */, 'HEADER',
       ARRAY_TO_STRING(ARRAY_CONSTRUCT_COMPACT(h.member_name, h.member_id, h.enrollment_date, h.last_flight_date,
                       h.tier_code, h.agent_name, h.state, h.country, h.post_code, h.date_of_birth, h.is_active), '|'),
       'HEADER_LAYOUT_MISMATCH', 'ERROR',
       'Header does not match agreed layout Member_Name|Member_Id|Enrollment_Date|Last_Flight_Date|Tier_Code|Agent_Name|State|Country|DOB|Is_Active'
FROM RAW.MEMBER_PROFILE_LANDING h
WHERE h.load_batch_id = $BATCH_ID AND h.record_type = 'H' AND h.source_system = 'SKYPOINTS_SPEC'
  AND ARRAY_TO_STRING(ARRAY_CONSTRUCT_COMPACT(h.member_name, h.member_id, h.enrollment_date, h.last_flight_date,
                      h.tier_code, h.agent_name, h.state, h.country, h.post_code, h.date_of_birth, h.is_active), '|')
      <> 'Member_Name|Member_Id|Enrollment_Date|Last_Flight_Date|Tier_Code|Agent_Name|State|Country|DOB|Is_Active';

INSERT INTO DQ.DQ_ISSUES (load_batch_id, feed_type, rule_code, severity, message)
SELECT $BATCH_ID, 'MEMBER_PROFILE', 'MISSING_HEADER', 'ERROR', 'No |H| header record in file'
WHERE NOT EXISTS (SELECT 1 FROM RAW.MEMBER_PROFILE_LANDING
                  WHERE load_batch_id = $BATCH_ID AND record_type = 'H')
  AND EXISTS (SELECT 1 FROM RAW.LOAD_BATCHES WHERE load_batch_id = $BATCH_ID AND source_system = 'SKYPOINTS_SPEC');

-- A2. Spec column the file does not carry (Post Code: layout pos. 9, absent in file)
INSERT INTO DQ.DQ_ISSUES (load_batch_id, feed_type, column_name, rule_code, severity, message)
SELECT $BATCH_ID, 'MEMBER_PROFILE', 'Post_Code', 'SPEC_COLUMN_MISSING', 'WARN',
       'Record layout defines Post Code (pos. 9) but the file does not send it'
FROM RAW.LOAD_BATCHES WHERE load_batch_id = $BATCH_ID AND source_system = 'SKYPOINTS_SPEC';

-- A3. Trailer record count (if the source sends |T|<count|)
INSERT INTO DQ.DQ_ISSUES (load_batch_id, feed_type, line_no, column_value, rule_code, severity, message)
SELECT $BATCH_ID, 'MEMBER_PROFILE', t.line_no, t.member_name, 'TRAILER_COUNT_MISMATCH', 'ERROR',
       'Trailer says ' || t.member_name || ' records, file has ' || d.cnt
FROM RAW.MEMBER_PROFILE_LANDING t
CROSS JOIN (SELECT COUNT(*) cnt FROM RAW.MEMBER_PROFILE_LANDING
            WHERE load_batch_id = $BATCH_ID AND record_type = 'D') d
WHERE t.load_batch_id = $BATCH_ID AND t.record_type = 'T'
  AND TRY_TO_NUMBER(t.member_name) IS DISTINCT FROM d.cnt;

-- A4. Row-count reconciliation landing -> staging (nothing dropped or doubled)
INSERT INTO DQ.DQ_ISSUES (load_batch_id, feed_type, rule_code, severity, message)
SELECT $BATCH_ID, 'MEMBER_PROFILE', 'ROW_COUNT_RECONCILIATION', 'ERROR',
       'Landed ' || landed_rows || ' detail rows, staged ' || staged_rows
FROM RAW.LOAD_BATCHES
WHERE load_batch_id = $BATCH_ID AND landed_rows IS DISTINCT FROM staged_rows;

-- -----------------------------------------------------------------------------
-- B. Record-level checks — one pass
-- -----------------------------------------------------------------------------
INSERT ALL
  -- Mandatory fields (spec: Member Name, Member ID, Enrollment Date = Y)
  WHEN member_name IS NULL THEN
    INTO DQ.DQ_ISSUES (load_batch_id, feed_type, line_no, record_key, column_name, column_value, rule_code, severity, message)
    VALUES (load_batch_id, 'MEMBER_PROFILE', line_no, member_key, 'member_name', raw_member_name, 'MANDATORY_MISSING', 'ERROR', 'Member Name is mandatory')
  WHEN member_id IS NULL AND source_system = 'SKYPOINTS_SPEC' THEN
    INTO DQ.DQ_ISSUES (load_batch_id, feed_type, line_no, record_key, column_name, column_value, rule_code, severity, message)
    VALUES (load_batch_id, 'MEMBER_PROFILE', line_no, member_key, 'member_id', raw_member_id, 'MANDATORY_MISSING', 'ERROR', 'Member ID is mandatory')
  WHEN raw_enrollment_date IS NULL THEN
    INTO DQ.DQ_ISSUES (load_batch_id, feed_type, line_no, record_key, column_name, column_value, rule_code, severity, message)
    VALUES (load_batch_id, 'MEMBER_PROFILE', line_no, member_key, 'enrollment_date', NULL, 'MANDATORY_MISSING', 'ERROR', 'Enrollment Date is mandatory')

  -- Ambiguous dates: two valid calendar readings -> refuse to guess
  WHEN REF.IS_AMBIGUOUS_DATE(raw_enrollment_date, event_date_fmt) THEN
    INTO DQ.DQ_ISSUES (load_batch_id, feed_type, line_no, record_key, column_name, column_value, rule_code, severity, message)
    VALUES (load_batch_id, 'MEMBER_PROFILE', line_no, member_key, 'enrollment_date', raw_enrollment_date, 'AMBIGUOUS_DATE', 'ERROR', 'Date has two valid M/D readings')
  WHEN REF.IS_AMBIGUOUS_DATE(raw_last_flight_date, event_date_fmt) THEN
    INTO DQ.DQ_ISSUES (load_batch_id, feed_type, line_no, record_key, column_name, column_value, rule_code, severity, message)
    VALUES (load_batch_id, 'MEMBER_PROFILE', line_no, member_key, 'last_flight_date', raw_last_flight_date, 'AMBIGUOUS_DATE', 'ERROR', 'Date has two valid M/D readings')
  WHEN REF.IS_AMBIGUOUS_DATE(raw_date_of_birth, dob_fmt) THEN
    INTO DQ.DQ_ISSUES (load_batch_id, feed_type, line_no, record_key, column_name, column_value, rule_code, severity, message)
    VALUES (load_batch_id, 'MEMBER_PROFILE', line_no, member_key, 'date_of_birth', raw_date_of_birth, 'AMBIGUOUS_DATE', 'ERROR', 'Date has two valid M/D readings')

  -- Invalid (unparseable / impossible) dates: ERROR when mandatory, WARN otherwise
  WHEN raw_enrollment_date IS NOT NULL AND enrollment_date IS NULL
       AND NOT REF.IS_AMBIGUOUS_DATE(raw_enrollment_date, event_date_fmt) THEN
    INTO DQ.DQ_ISSUES (load_batch_id, feed_type, line_no, record_key, column_name, column_value, rule_code, severity, message)
    VALUES (load_batch_id, 'MEMBER_PROFILE', line_no, member_key, 'enrollment_date', raw_enrollment_date, 'INVALID_DATE', 'ERROR', 'Not a valid ' || event_date_fmt || ' date')
  WHEN raw_last_flight_date IS NOT NULL AND last_flight_date IS NULL
       AND NOT REF.IS_AMBIGUOUS_DATE(raw_last_flight_date, event_date_fmt) THEN
    INTO DQ.DQ_ISSUES (load_batch_id, feed_type, line_no, record_key, column_name, column_value, rule_code, severity, message)
    VALUES (load_batch_id, 'MEMBER_PROFILE', line_no, member_key, 'last_flight_date', raw_last_flight_date, 'INVALID_DATE', 'WARN', 'Not a valid ' || event_date_fmt || ' date')
  WHEN raw_date_of_birth IS NOT NULL AND date_of_birth IS NULL
       AND NOT REF.IS_AMBIGUOUS_DATE(raw_date_of_birth, dob_fmt) THEN
    INTO DQ.DQ_ISSUES (load_batch_id, feed_type, line_no, record_key, column_name, column_value, rule_code, severity, message)
    VALUES (load_batch_id, 'MEMBER_PROFILE', line_no, member_key, 'date_of_birth', raw_date_of_birth, 'INVALID_DATE', 'WARN', 'Not a valid ' || dob_fmt || ' date')

  -- Future / inconsistent dates
  WHEN date_of_birth > as_of_date OR enrollment_date > as_of_date THEN
    INTO DQ.DQ_ISSUES (load_batch_id, feed_type, line_no, record_key, column_name, column_value, rule_code, severity, message)
    VALUES (load_batch_id, 'MEMBER_PROFILE', line_no, member_key, IFF(date_of_birth > as_of_date, 'date_of_birth', 'enrollment_date'),
            TO_VARCHAR(IFF(date_of_birth > as_of_date, date_of_birth, enrollment_date)), 'FUTURE_DATE', 'ERROR', 'Date is in the future')
  WHEN last_flight_date > as_of_date THEN
    INTO DQ.DQ_ISSUES (load_batch_id, feed_type, line_no, record_key, column_name, column_value, rule_code, severity, message)
    VALUES (load_batch_id, 'MEMBER_PROFILE', line_no, member_key, 'last_flight_date', TO_VARCHAR(last_flight_date), 'FUTURE_DATE', 'WARN', 'Flight date is in the future')
  WHEN last_flight_date < enrollment_date THEN
    INTO DQ.DQ_ISSUES (load_batch_id, feed_type, line_no, record_key, column_name, column_value, rule_code, severity, message)
    VALUES (load_batch_id, 'MEMBER_PROFILE', line_no, member_key, 'last_flight_date', TO_VARCHAR(last_flight_date), 'FLIGHT_BEFORE_ENROLLMENT', 'WARN', 'Last flight precedes enrollment')
  WHEN age > 120 THEN
    INTO DQ.DQ_ISSUES (load_batch_id, feed_type, line_no, record_key, column_name, column_value, rule_code, severity, message)
    VALUES (load_batch_id, 'MEMBER_PROFILE', line_no, member_key, 'age', TO_VARCHAR(age), 'AGE_OUT_OF_RANGE', 'ERROR', 'Age above 120')
  WHEN age > 100 AND age <= 120 THEN
    INTO DQ.DQ_ISSUES (load_batch_id, feed_type, line_no, record_key, column_name, column_value, rule_code, severity, message)
    VALUES (load_batch_id, 'MEMBER_PROFILE', line_no, member_key, 'age', TO_VARCHAR(age), 'AGE_OUT_OF_RANGE', 'WARN', 'Age above 100 — verify DOB')

  -- Field lengths from the record layout (checked on RAW values, before truncation)
  WHEN LENGTH(raw_member_name) > 255 OR LENGTH(raw_member_id) > 18 OR LENGTH(raw_tier_code) > 5
       OR LENGTH(raw_agent_name) > 255 OR LENGTH(raw_state) > 5 OR LENGTH(raw_country) > 5
       OR LENGTH(raw_post_code) > 5 OR LENGTH(raw_is_active) > 1 THEN
    INTO DQ.DQ_ISSUES (load_batch_id, feed_type, line_no, record_key, column_name, rule_code, severity, message)
    VALUES (load_batch_id, 'MEMBER_PROFILE', line_no, member_key, 'multiple', 'LENGTH_EXCEEDED', 'ERROR', 'A value exceeds the record-layout field length')

  -- Country routing
  WHEN country_code IS NULL THEN
    INTO DQ.DQ_ISSUES (load_batch_id, feed_type, line_no, record_key, column_name, column_value, rule_code, severity, message)
    VALUES (load_batch_id, 'MEMBER_PROFILE', line_no, member_key, 'country', raw_country, 'UNKNOWN_COUNTRY', 'ERROR', 'Country cannot be mapped to a target table')
  WHEN country_code IS NOT NULL AND UPPER(TRIM(raw_country)) <> country_code THEN
    INTO DQ.DQ_ISSUES (load_batch_id, feed_type, line_no, record_key, column_name, column_value, rule_code, severity, message)
    VALUES (load_batch_id, 'MEMBER_PROFILE', line_no, member_key, 'country', raw_country, 'COUNTRY_ALIAS_NORMALISED', 'WARN', 'Normalised to ' || country_code)

  -- Reference / domain values
  WHEN tier_code IS NOT NULL AND tier_known = FALSE THEN
    INTO DQ.DQ_ISSUES (load_batch_id, feed_type, line_no, record_key, column_name, column_value, rule_code, severity, message)
    VALUES (load_batch_id, 'MEMBER_PROFILE', line_no, member_key, 'tier_code', tier_code, 'INVALID_TIER', 'WARN', 'Tier not in REF.TIERS')
  WHEN is_active IS NOT NULL AND is_active NOT IN ('A', 'I') THEN
    INTO DQ.DQ_ISSUES (load_batch_id, feed_type, line_no, record_key, column_name, column_value, rule_code, severity, message)
    VALUES (load_batch_id, 'MEMBER_PROFILE', line_no, member_key, 'is_active', is_active, 'INVALID_ACTIVE_FLAG', 'WARN', 'Expected A or I')
  WHEN raw_post_code IS NOT NULL AND post_code IS NULL THEN
    INTO DQ.DQ_ISSUES (load_batch_id, feed_type, line_no, record_key, column_name, column_value, rule_code, severity, message)
    VALUES (load_batch_id, 'MEMBER_PROFILE', line_no, member_key, 'post_code', raw_post_code, 'POST_CODE_NOT_NUMERIC', 'WARN', 'Post Code is INT(5)')
  WHEN member_id IS NOT NULL AND (NOT REGEXP_LIKE(member_id, '^[0-9]+$') OR LENGTH(member_id) <> dominant_id_length) THEN
    INTO DQ.DQ_ISSUES (load_batch_id, feed_type, line_no, record_key, column_name, column_value, rule_code, severity, message)
    VALUES (load_batch_id, 'MEMBER_PROFILE', line_no, member_key, 'member_id', member_id, 'MEMBER_ID_FORMAT', 'WARN',
            'Expected ' || dominant_id_length || ' digits — possible truncation upstream')

  -- Key uniqueness within the file
  WHEN dup_copies > 1 AND dup_variants = 1 AND copy_rank > 1 THEN
    INTO DQ.DQ_ISSUES (load_batch_id, feed_type, line_no, record_key, column_name, rule_code, severity, message)
    VALUES (load_batch_id, 'MEMBER_PROFILE', line_no, member_key, 'member_key', 'DUPLICATE_KEY_IN_BATCH', 'WARN', 'Identical duplicate — first copy kept')
  WHEN dup_variants > 1 THEN
    INTO DQ.DQ_ISSUES (load_batch_id, feed_type, line_no, record_key, column_name, rule_code, severity, message)
    VALUES (load_batch_id, 'MEMBER_PROFILE', line_no, member_key, 'member_key', 'DUPLICATE_KEY_IN_BATCH', 'ERROR', 'Same key with conflicting values in one file')
  WHEN names_per_ids > 1 THEN
    INTO DQ.DQ_ISSUES (load_batch_id, feed_type, line_no, record_key, column_name, column_value, rule_code, severity, message)
    VALUES (load_batch_id, 'MEMBER_PROFILE', line_no, member_key, 'member_name', member_name, 'DUPLICATE_NAME', 'WARN', 'Spec key column (Member Name) is shared by several Member IDs')
SELECT
  s.*,
  f.event_date_fmt, f.dob_fmt,
  l.member_name      AS raw_member_name,
  l.member_id        AS raw_member_id,
  l.enrollment_date  AS raw_enrollment_date,
  l.last_flight_date AS raw_last_flight_date,
  l.date_of_birth    AS raw_date_of_birth,
  l.tier_code        AS raw_tier_code,
  l.agent_name       AS raw_agent_name,
  l.state            AS raw_state,
  l.country          AS raw_country,
  l.post_code        AS raw_post_code,
  l.is_active        AS raw_is_active,
  (t.tier_code IS NOT NULL) AS tier_known,
  MODE(LENGTH(s.member_id)) OVER ()                               AS dominant_id_length,
  COUNT(*) OVER (PARTITION BY s.member_key)                       AS dup_copies,
  COUNT(DISTINCT row_hash) OVER (PARTITION BY s.member_key)       AS dup_variants,
  ROW_NUMBER() OVER (PARTITION BY s.member_key ORDER BY s.line_no) AS copy_rank,
  COUNT(DISTINCT s.member_id) OVER (PARTITION BY UPPER(s.member_name)) AS names_per_ids
FROM (
  SELECT st.*,
         HASH(st.member_name, st.enrollment_date, st.last_flight_date, st.tier_code, st.agent_name,
              st.state_code, st.country_code, st.post_code, st.date_of_birth, st.is_active) AS row_hash
  FROM STAGING.STG_MEMBER_PROFILE st
  WHERE st.load_batch_id = $BATCH_ID
) s
JOIN RAW.MEMBER_PROFILE_LANDING l ON l.load_batch_id = s.load_batch_id AND l.line_no = s.line_no
JOIN REF.SOURCE_DATE_FORMATS f    ON f.source_system = s.source_system
LEFT JOIN REF.TIERS t             ON t.tier_code = s.tier_code;

-- NOTE: Snowflake's INSERT ALL evaluates *every* WHEN clause (unlike INSERT FIRST),
-- so one row can raise several issues in the single pass — which is what we want.
-- COUNT(DISTINCT ...) and MODE() are used as unordered window functions, which
-- Snowflake supports (DISTINCT windows may not carry an ORDER BY).

-- -----------------------------------------------------------------------------
-- C. Derive dq_status per staging row
-- -----------------------------------------------------------------------------
UPDATE STAGING.STG_MEMBER_PROFILE s
SET dq_status = CASE
      WHEN i.errors > 0      THEN 'REJECTED'
      WHEN i.duplicates > 0  THEN 'DUPLICATE'
      WHEN i.warnings > 0    THEN 'WARN'
      ELSE 'VALID' END
FROM (
  SELECT st.line_no,
         COUNT_IF(d.severity = 'ERROR')                                         AS errors,
         COUNT_IF(d.rule_code = 'DUPLICATE_KEY_IN_BATCH' AND d.severity = 'WARN') AS duplicates,
         COUNT_IF(d.severity = 'WARN')                                          AS warnings
  FROM STAGING.STG_MEMBER_PROFILE st
  LEFT JOIN DQ.DQ_ISSUES d ON d.load_batch_id = st.load_batch_id AND d.line_no = st.line_no
  WHERE st.load_batch_id = $BATCH_ID
  GROUP BY st.line_no
) i
WHERE s.load_batch_id = $BATCH_ID AND s.line_no = i.line_no;

-- A batch-level ERROR (bad header, trailer mismatch, reconciliation) blocks the whole file.
UPDATE STAGING.STG_MEMBER_PROFILE
SET dq_status = 'REJECTED'
WHERE load_batch_id = $BATCH_ID
  AND EXISTS (SELECT 1 FROM DQ.DQ_ISSUES
              WHERE load_batch_id = $BATCH_ID AND line_no IS NULL AND severity = 'ERROR');

UPDATE RAW.LOAD_BATCHES
SET rejected_rows = (SELECT COUNT(*) FROM STAGING.STG_MEMBER_PROFILE
                     WHERE load_batch_id = $BATCH_ID AND dq_status = 'REJECTED')
WHERE load_batch_id = $BATCH_ID;
