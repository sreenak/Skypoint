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
-- Record-level rules run in a single pass: each record builds an array of its
-- issues and LATERAL FLATTEN expands it (billions of rows/day).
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
FROM RAW.LOAD_BATCHES b
WHERE b.load_batch_id = $BATCH_ID AND b.source_system = 'SKYPOINTS_SPEC'
  AND NOT EXISTS (SELECT 1 FROM RAW.MEMBER_PROFILE_LANDING
                  WHERE load_batch_id = $BATCH_ID AND record_type = 'H');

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
-- B. Record-level checks — one pass over the batch
--    Each record builds an array of the issues it has (NULL = rule passed,
--    dropped by ARRAY_CONSTRUCT_COMPACT); LATERAL FLATTEN turns that array
--    into one DQ row per issue. The batch is scanned once no matter how many
--    rules there are.
-- -----------------------------------------------------------------------------
INSERT INTO DQ.DQ_ISSUES (load_batch_id, feed_type, line_no, record_key, column_name, column_value, rule_code, severity, message)
SELECT
  r.load_batch_id, 'MEMBER_PROFILE', r.line_no, r.member_key,
  i.value:col::VARCHAR, LEFT(i.value:val::VARCHAR, 1000), i.value:rule::VARCHAR, i.value:sev::VARCHAR, i.value:msg::VARCHAR
FROM (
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
    (t.tier_code IS NOT NULL)                                        AS tier_known,
    MODE(LENGTH(s.member_id)) OVER ()                                AS dominant_id_length,
    COUNT(*) OVER (PARTITION BY s.member_key)                        AS dup_copies,
    ROW_NUMBER() OVER (PARTITION BY s.member_key ORDER BY s.line_no) AS copy_rank,
    k.dup_variants,
    n.ids_per_name
  FROM STAGING.STG_MEMBER_PROFILE s
  JOIN RAW.MEMBER_PROFILE_LANDING l ON l.load_batch_id = s.load_batch_id AND l.line_no = s.line_no
  JOIN REF.SOURCE_DATE_FORMATS f    ON f.source_system = s.source_system
  LEFT JOIN REF.TIERS t             ON t.tier_code = s.tier_code
  -- distinct contents per key (identical copies vs conflicting ones)
  LEFT JOIN (
    SELECT member_key,
           COUNT(DISTINCT HASH(member_name, enrollment_date, last_flight_date, tier_code, agent_name, state_code,
                               country_code, post_code, date_of_birth, is_active)) AS dup_variants
    FROM STAGING.STG_MEMBER_PROFILE WHERE load_batch_id = $BATCH_ID GROUP BY member_key
  ) k ON k.member_key = s.member_key
  -- the spec's key column (Member Name) shared by several member ids
  LEFT JOIN (
    SELECT UPPER(member_name) AS name_key, COUNT(DISTINCT member_id) AS ids_per_name
    FROM STAGING.STG_MEMBER_PROFILE WHERE load_batch_id = $BATCH_ID GROUP BY 1
  ) n ON n.name_key = UPPER(s.member_name)
  WHERE s.load_batch_id = $BATCH_ID
) r,
LATERAL FLATTEN(input => ARRAY_CONSTRUCT_COMPACT(

  -- Mandatory fields (spec: Member Name, Member ID, Enrollment Date = Y)
  IFF(r.member_name IS NULL,
      OBJECT_CONSTRUCT('rule', 'MANDATORY_MISSING', 'sev', 'ERROR', 'col', 'member_name', 'val', r.raw_member_name,
                       'msg', 'Member Name is mandatory'), NULL),
  IFF(r.member_id IS NULL AND r.source_system = 'SKYPOINTS_SPEC',
      OBJECT_CONSTRUCT('rule', 'MANDATORY_MISSING', 'sev', 'ERROR', 'col', 'member_id', 'val', r.raw_member_id,
                       'msg', 'Member ID is mandatory'), NULL),
  IFF(r.raw_enrollment_date IS NULL,
      OBJECT_CONSTRUCT('rule', 'MANDATORY_MISSING', 'sev', 'ERROR', 'col', 'enrollment_date',
                       'msg', 'Enrollment Date is mandatory'), NULL),

  -- Ambiguous dates: two valid calendar readings -> refuse to guess
  IFF(REF.IS_AMBIGUOUS_DATE(r.raw_enrollment_date, r.event_date_fmt),
      OBJECT_CONSTRUCT('rule', 'AMBIGUOUS_DATE', 'sev', 'ERROR', 'col', 'enrollment_date', 'val', r.raw_enrollment_date,
                       'msg', 'Date has two valid month/day readings'), NULL),
  IFF(REF.IS_AMBIGUOUS_DATE(r.raw_last_flight_date, r.event_date_fmt),
      OBJECT_CONSTRUCT('rule', 'AMBIGUOUS_DATE', 'sev', 'ERROR', 'col', 'last_flight_date', 'val', r.raw_last_flight_date,
                       'msg', 'Date has two valid month/day readings'), NULL),
  IFF(REF.IS_AMBIGUOUS_DATE(r.raw_date_of_birth, r.dob_fmt),
      OBJECT_CONSTRUCT('rule', 'AMBIGUOUS_DATE', 'sev', 'ERROR', 'col', 'date_of_birth', 'val', r.raw_date_of_birth,
                       'msg', 'Date has two valid month/day readings'), NULL),

  -- Invalid (unparseable / impossible) dates: ERROR when mandatory, WARN otherwise
  IFF(r.raw_enrollment_date IS NOT NULL AND r.enrollment_date IS NULL
        AND NOT REF.IS_AMBIGUOUS_DATE(r.raw_enrollment_date, r.event_date_fmt),
      OBJECT_CONSTRUCT('rule', 'INVALID_DATE', 'sev', 'ERROR', 'col', 'enrollment_date', 'val', r.raw_enrollment_date,
                       'msg', 'Not a valid ' || r.event_date_fmt || ' date'), NULL),
  IFF(r.raw_last_flight_date IS NOT NULL AND r.last_flight_date IS NULL
        AND NOT REF.IS_AMBIGUOUS_DATE(r.raw_last_flight_date, r.event_date_fmt),
      OBJECT_CONSTRUCT('rule', 'INVALID_DATE', 'sev', 'WARN', 'col', 'last_flight_date', 'val', r.raw_last_flight_date,
                       'msg', 'Not a valid ' || r.event_date_fmt || ' date'), NULL),
  IFF(r.raw_date_of_birth IS NOT NULL AND r.date_of_birth IS NULL
        AND NOT REF.IS_AMBIGUOUS_DATE(r.raw_date_of_birth, r.dob_fmt),
      OBJECT_CONSTRUCT('rule', 'INVALID_DATE', 'sev', 'WARN', 'col', 'date_of_birth', 'val', r.raw_date_of_birth,
                       'msg', 'Not a valid ' || r.dob_fmt || ' date'), NULL),

  -- Future / inconsistent dates
  IFF(r.date_of_birth > r.as_of_date,
      OBJECT_CONSTRUCT('rule', 'FUTURE_DATE', 'sev', 'ERROR', 'col', 'date_of_birth', 'val', TO_VARCHAR(r.date_of_birth),
                       'msg', 'Date of birth is after the as-of date'), NULL),
  IFF(r.enrollment_date > r.as_of_date,
      OBJECT_CONSTRUCT('rule', 'FUTURE_DATE', 'sev', 'ERROR', 'col', 'enrollment_date', 'val', TO_VARCHAR(r.enrollment_date),
                       'msg', 'Enrollment date is after the as-of date'), NULL),
  IFF(r.last_flight_date > r.as_of_date,
      OBJECT_CONSTRUCT('rule', 'FUTURE_DATE', 'sev', 'WARN', 'col', 'last_flight_date', 'val', TO_VARCHAR(r.last_flight_date),
                       'msg', 'Flight date is after the as-of date'), NULL),
  IFF(r.last_flight_date < r.enrollment_date,
      OBJECT_CONSTRUCT('rule', 'FLIGHT_BEFORE_ENROLLMENT', 'sev', 'WARN', 'col', 'last_flight_date', 'val', TO_VARCHAR(r.last_flight_date),
                       'msg', 'Last flight precedes enrollment'), NULL),
  IFF(r.enrollment_date < r.date_of_birth,
      OBJECT_CONSTRUCT('rule', 'ENROLLED_BEFORE_BIRTH', 'sev', 'ERROR', 'col', 'enrollment_date', 'val', TO_VARCHAR(r.enrollment_date),
                       'msg', 'Enrollment precedes date of birth'), NULL),
  IFF(r.age > 120,
      OBJECT_CONSTRUCT('rule', 'AGE_OUT_OF_RANGE', 'sev', 'ERROR', 'col', 'age', 'val', TO_VARCHAR(r.age),
                       'msg', 'Age above 120'), NULL),
  IFF(r.age > 100 AND r.age <= 120,
      OBJECT_CONSTRUCT('rule', 'AGE_OUT_OF_RANGE', 'sev', 'WARN', 'col', 'age', 'val', TO_VARCHAR(r.age),
                       'msg', 'Age above 100 - verify date of birth'), NULL),

  -- Field lengths from the record layout (checked on RAW values, before truncation)
  IFF(LENGTH(r.raw_member_name) > 255 OR LENGTH(r.raw_member_id) > 18 OR LENGTH(r.raw_tier_code) > 5
        OR LENGTH(r.raw_agent_name) > 255 OR LENGTH(r.raw_state) > 5 OR LENGTH(r.raw_country) > 5
        OR LENGTH(r.raw_post_code) > 5 OR LENGTH(r.raw_is_active) > 1,
      OBJECT_CONSTRUCT('rule', 'LENGTH_EXCEEDED', 'sev', 'ERROR', 'col', 'multiple',
                       'msg', 'A value exceeds the record-layout field length'), NULL),

  -- Country routing
  IFF(r.country_code IS NULL,
      OBJECT_CONSTRUCT('rule', 'UNKNOWN_COUNTRY', 'sev', 'ERROR', 'col', 'country', 'val', r.raw_country,
                       'msg', 'Country cannot be mapped to a country table'), NULL),
  IFF(r.country_code IS NOT NULL AND UPPER(TRIM(r.raw_country)) <> r.country_code,
      OBJECT_CONSTRUCT('rule', 'COUNTRY_ALIAS_NORMALISED', 'sev', 'WARN', 'col', 'country', 'val', r.raw_country,
                       'msg', 'Normalised to ' || r.country_code), NULL),

  -- Reference / domain values
  IFF(r.tier_code IS NOT NULL AND NOT r.tier_known,
      OBJECT_CONSTRUCT('rule', 'INVALID_TIER', 'sev', 'WARN', 'col', 'tier_code', 'val', r.tier_code,
                       'msg', 'Tier not in REF.TIERS'), NULL),
  IFF(r.is_active IS NOT NULL AND r.is_active NOT IN ('A', 'I'),
      OBJECT_CONSTRUCT('rule', 'INVALID_ACTIVE_FLAG', 'sev', 'WARN', 'col', 'is_active', 'val', r.is_active,
                       'msg', 'Expected A or I'), NULL),
  IFF(r.raw_post_code IS NOT NULL AND r.post_code IS NULL,
      OBJECT_CONSTRUCT('rule', 'POST_CODE_NOT_NUMERIC', 'sev', 'WARN', 'col', 'post_code', 'val', r.raw_post_code,
                       'msg', 'Post Code is INT(5)'), NULL),
  IFF(r.member_id IS NOT NULL AND (NOT REGEXP_LIKE(r.member_id, '^[0-9]+$') OR LENGTH(r.member_id) <> r.dominant_id_length),
      OBJECT_CONSTRUCT('rule', 'MEMBER_ID_FORMAT', 'sev', 'WARN', 'col', 'member_id', 'val', r.member_id,
                       'msg', 'Expected ' || r.dominant_id_length || ' digits - possible truncation upstream'), NULL),

  -- Key uniqueness within the file
  IFF(r.dup_copies > 1 AND r.dup_variants = 1 AND r.copy_rank > 1,
      OBJECT_CONSTRUCT('rule', 'DUPLICATE_KEY_IN_BATCH', 'sev', 'WARN', 'col', 'member_key',
                       'msg', 'Identical duplicate - first copy kept'), NULL),
  IFF(r.dup_variants > 1,
      OBJECT_CONSTRUCT('rule', 'DUPLICATE_KEY_IN_BATCH', 'sev', 'ERROR', 'col', 'member_key',
                       'msg', 'Same key with conflicting values in one file'), NULL),
  IFF(r.ids_per_name > 1,
      OBJECT_CONSTRUCT('rule', 'DUPLICATE_NAME', 'sev', 'WARN', 'col', 'member_name', 'val', r.member_name,
                       'msg', 'Spec key column (Member Name) is shared by several Member IDs'), NULL)
)) i;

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
