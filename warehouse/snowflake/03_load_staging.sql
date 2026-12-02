-- =============================================================================
-- SkyPoints — 03_load_staging.sql
-- RAW landing -> STAGING with typing, normalisation and derived columns:
--   * Age           full years between date_of_birth and as_of_date
--   * Stale_Member  days since last_flight_date > 90
-- =============================================================================

-- -----------------------------------------------------------------------------
-- Date helpers. Formats are explicit per source/column; nothing is guessed.
-- -----------------------------------------------------------------------------

-- Two readings of an un-padded 7-digit M/D/YYYY value, e.g. '1052022':
--   'M DD YYYY' -> 01/05/2022      'MM D YYYY' -> 10/05/2022
CREATE OR REPLACE FUNCTION REF.MDY7_AS_M_DD(v VARCHAR) RETURNS DATE AS
$$ TRY_TO_DATE('0' || v, 'MMDDYYYY') $$;

CREATE OR REPLACE FUNCTION REF.MDY7_AS_MM_D(v VARCHAR) RETURNS DATE AS
$$ TRY_TO_DATE(SUBSTR(v, 1, 2) || '0' || SUBSTR(v, 3), 'MMDDYYYY') $$;

-- TRUE when a value has two different valid calendar readings.
CREATE OR REPLACE FUNCTION REF.IS_AMBIGUOUS_DATE(v VARCHAR, fmt VARCHAR) RETURNS BOOLEAN AS
$$
  fmt = 'MDY_FLEX'
  AND REGEXP_LIKE(TRIM(v), '^[0-9]{7}$')
  AND REF.MDY7_AS_M_DD(TRIM(v)) IS NOT NULL
  AND REF.MDY7_AS_MM_D(TRIM(v)) IS NOT NULL
  AND REF.MDY7_AS_M_DD(TRIM(v)) <> REF.MDY7_AS_MM_D(TRIM(v))
$$;

-- Parse with an explicit format; NULL when invalid or ambiguous.
--   YYYYMMDD  spec dates (Enrollment_Date, Last_Flight_Date)
--   MMDDYYYY  spec DOB (and its 7-digit leading-zero-lost variant)
--   MDY_FLEX  legacy USA extract: MMDDYYYY or un-padded MDDYYYY
--   M/D/YYYY  legacy IND extract
--   ISO       legacy AUS extract (YYYY-MM-DD)
CREATE OR REPLACE FUNCTION REF.PARSE_DATE(v VARCHAR, fmt VARCHAR) RETURNS DATE AS
$$
  CASE
    WHEN v IS NULL OR TRIM(v) = '' THEN NULL
    WHEN fmt = 'YYYYMMDD' AND REGEXP_LIKE(TRIM(v), '^[0-9]{8}$')
      THEN TRY_TO_DATE(TRIM(v), 'YYYYMMDD')
    WHEN fmt = 'ISO' AND REGEXP_LIKE(TRIM(v), '^[0-9]{4}-[0-9]{2}-[0-9]{2}$')
      THEN TRY_TO_DATE(TRIM(v), 'YYYY-MM-DD')
    WHEN fmt = 'M/D/YYYY' AND REGEXP_LIKE(TRIM(v), '^[0-9]{1,2}/[0-9]{1,2}/[0-9]{4}$')
      THEN TRY_TO_DATE(LPAD(SPLIT_PART(TRIM(v), '/', 1), 2, '0') || LPAD(SPLIT_PART(TRIM(v), '/', 2), 2, '0')
                       || SPLIT_PART(TRIM(v), '/', 3), 'MMDDYYYY')
    WHEN fmt IN ('MMDDYYYY', 'MDY_FLEX') AND REGEXP_LIKE(TRIM(v), '^[0-9]{8}$')
      THEN TRY_TO_DATE(TRIM(v), 'MMDDYYYY')
    WHEN fmt IN ('MMDDYYYY', 'MDY_FLEX') AND REGEXP_LIKE(TRIM(v), '^[0-9]{7}$')
      THEN CASE
             WHEN REF.MDY7_AS_M_DD(TRIM(v)) IS NOT NULL AND REF.MDY7_AS_MM_D(TRIM(v)) IS NOT NULL
                  AND REF.MDY7_AS_M_DD(TRIM(v)) <> REF.MDY7_AS_MM_D(TRIM(v)) THEN NULL   -- ambiguous
             ELSE COALESCE(REF.MDY7_AS_M_DD(TRIM(v)), REF.MDY7_AS_MM_D(TRIM(v)))
           END
    ELSE NULL
  END
$$;

-- Full years between two dates (birthday-aware).
CREATE OR REPLACE FUNCTION REF.AGE_IN_YEARS(dob DATE, as_of DATE) RETURNS NUMBER AS
$$
  IFF(dob IS NULL, NULL,
      DATEDIFF('year', dob, as_of)
      - IFF(DATEADD('year', DATEDIFF('year', dob, as_of), dob) > as_of, 1, 0))
$$;

-- Date format per source system and column (config, not code)
CREATE OR REPLACE VIEW REF.SOURCE_DATE_FORMATS AS
SELECT * FROM VALUES
  -- source_system,   enrollment/flight fmt, dob fmt
  ('SKYPOINTS_SPEC', 'YYYYMMDD', 'MMDDYYYY'),
  ('LEGACY_AUS',     'ISO',      'ISO'),
  ('LEGACY_IND',     'M/D/YYYY', 'M/D/YYYY'),
  ('LEGACY_USA',     'MDY_FLEX', 'MDY_FLEX')
AS t(source_system, event_date_fmt, dob_fmt);

-- -----------------------------------------------------------------------------
-- Staging load for one batch. AS_OF_DATE defaults to today; pass the business
-- date explicitly when re-running history so Age/Stale are reproducible.
-- -----------------------------------------------------------------------------
SET AS_OF_DATE = CURRENT_DATE();
-- SET BATCH_ID = <load_batch_id>;   (set by the orchestrator)

INSERT INTO STAGING.STG_MEMBER_PROFILE (
  load_batch_id, file_name, file_date, line_no, source_system, source_record_id,
  key_strategy, member_key, member_id, member_name,
  enrollment_date, last_flight_date, tier_code, agent_name, state_code,
  country_raw, country_code, post_code, date_of_birth, is_active, member_type,
  age, days_since_flight, stale_member, as_of_date, dq_status)
WITH src AS (
  SELECT
    l.*,
    NULLIF(TRIM(l.member_id), '')                         AS member_id_c,
    NULLIF(REGEXP_REPLACE(TRIM(l.member_name), '\\s+', ' '), '') AS member_name_c,
    REF.PARSE_DATE(l.enrollment_date,  f.event_date_fmt)  AS enrollment_dt,
    REF.PARSE_DATE(l.last_flight_date, f.event_date_fmt)  AS last_flight_dt,
    REF.PARSE_DATE(l.date_of_birth,    f.dob_fmt)         AS dob_dt
  FROM RAW.MEMBER_PROFILE_LANDING l
  JOIN REF.SOURCE_DATE_FORMATS f ON f.source_system = l.source_system
  WHERE l.load_batch_id = $BATCH_ID
    AND l.record_type = 'D'
)
SELECT
  s.load_batch_id, s.file_name, s.file_date, s.line_no, s.source_system, s.source_record_id,
  IFF(s.member_id_c IS NOT NULL, 'MEMBER_ID', 'NAME')                       AS key_strategy,
  -- Prefixed so an ID and a name can never collide in the key space
  CASE WHEN s.member_id_c   IS NOT NULL THEN 'ID:'   || s.member_id_c
       WHEN s.member_name_c IS NOT NULL THEN 'NAME:' || UPPER(s.member_name_c)
  END                                                                       AS member_key,
  LEFT(s.member_id_c, 18),
  LEFT(s.member_name_c, 255),
  s.enrollment_dt,
  s.last_flight_dt,
  LEFT(UPPER(TRIM(s.tier_code)), 5),
  LEFT(TRIM(s.agent_name), 255),
  LEFT(UPPER(TRIM(s.state)), 5),
  s.country,
  a.country_code,
  TRY_TO_NUMBER(s.post_code),
  s.dob_dt,
  LEFT(UPPER(TRIM(s.is_active)), 1),
  LEFT(UPPER(TRIM(s.member_type)), 1),
  -- Derived: Age
  REF.AGE_IN_YEARS(s.dob_dt, $AS_OF_DATE)                                   AS age,
  -- Derived: Stale_Member. A member who never flew is measured from enrollment.
  DATEDIFF('day', COALESCE(s.last_flight_dt, s.enrollment_dt), $AS_OF_DATE) AS days_since_flight,
  DATEDIFF('day', COALESCE(s.last_flight_dt, s.enrollment_dt), $AS_OF_DATE) > 90 AS stale_member,
  $AS_OF_DATE,
  'PENDING'
FROM src s
LEFT JOIN REF.COUNTRY_ALIASES a ON a.alias = UPPER(TRIM(s.country));

UPDATE RAW.LOAD_BATCHES
SET staged_rows = (SELECT COUNT(*) FROM STAGING.STG_MEMBER_PROFILE WHERE load_batch_id = $BATCH_ID)
WHERE load_batch_id = $BATCH_ID;

-- Daily refresh of the derived columns for members already in targets: Age and
-- Stale_Member drift with time even when no new record arrives.
-- (Run by the nightly task in 07_orchestration.sql against CORE tables.)
