-- =============================================================================
-- SkyPoints — 01_ddl.sql
-- DDL for reference, raw/landing, staging, country target, redemption and
-- data-quality tables (Snowflake).
--
-- Schemas
--   REF      reference data (countries + aliases, tiers, dq rules)
--   RAW      lossless landing tables, every business column VARCHAR
--   STAGING  typed, normalised, derived columns, dq_status
--   CORE     country target tables + redemptions + members_current view
--   DQ       data-quality issue log
-- =============================================================================

CREATE DATABASE IF NOT EXISTS SKYPOINTS;
USE DATABASE SKYPOINTS;

CREATE SCHEMA IF NOT EXISTS REF;
CREATE SCHEMA IF NOT EXISTS RAW;
CREATE SCHEMA IF NOT EXISTS STAGING;
CREATE SCHEMA IF NOT EXISTS CORE;
CREATE SCHEMA IF NOT EXISTS DQ;

-- -----------------------------------------------------------------------------
-- File formats and stage
-- -----------------------------------------------------------------------------
-- Records look like: |D|Elena|223457|20101012|...   (leading pipe => $1 is empty)
CREATE FILE FORMAT IF NOT EXISTS RAW.FF_MEMBER_PIPE
  TYPE = CSV
  FIELD_DELIMITER = '|'
  SKIP_HEADER = 0                 -- header record is loaded and validated, not skipped
  TRIM_SPACE = TRUE
  NULL_IF = ('', 'NULL', 'null', 'N/A')
  EMPTY_FIELD_AS_NULL = TRUE
  ERROR_ON_COLUMN_COUNT_MISMATCH = FALSE  -- spec says 11 columns, file has 10: handled by DQ, not by load failure
  ENCODING = 'UTF8';

CREATE FILE FORMAT IF NOT EXISTS RAW.FF_REDEMPTION_JSON
  TYPE = JSON
  STRIP_OUTER_ARRAY = TRUE;       -- one landing row per member object

-- Cloud storage location the source system drops files into.
CREATE STAGE IF NOT EXISTS RAW.SKYPOINTS_INBOUND
  URL = 's3://skypoints-inbound/'           -- placeholder
  STORAGE_INTEGRATION = SKYPOINTS_S3_INT;   -- placeholder

-- -----------------------------------------------------------------------------
-- Reference data
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS REF.COUNTRIES (
  country_code   VARCHAR(3)   NOT NULL PRIMARY KEY,  -- ISO 3166-1 alpha-3
  country_name   VARCHAR(100) NOT NULL,
  target_table   VARCHAR(100) NOT NULL UNIQUE        -- e.g. CORE.TABLE_INDIA
);

CREATE TABLE IF NOT EXISTS REF.COUNTRY_ALIASES (
  alias          VARCHAR(20)  NOT NULL PRIMARY KEY,  -- value as sent by source, upper-cased
  country_code   VARCHAR(3)   NOT NULL REFERENCES REF.COUNTRIES(country_code)
);

CREATE TABLE IF NOT EXISTS REF.TIERS (
  tier_code      VARCHAR(5)   NOT NULL PRIMARY KEY,
  tier_name      VARCHAR(50)  NOT NULL,
  tier_rank      SMALLINT     NOT NULL
);

MERGE INTO REF.COUNTRIES t USING (
  SELECT * FROM VALUES
    ('USA', 'United States', 'CORE.TABLE_USA'),
    ('IND', 'India',         'CORE.TABLE_INDIA'),
    ('AUS', 'Australia',     'CORE.TABLE_AUSTRALIA'),
    ('CAN', 'Canada',        'CORE.TABLE_CANADA'),
    ('PHL', 'Philippines',   'CORE.TABLE_PHILIPPINES')
  AS s(country_code, country_name, target_table)
) s ON t.country_code = s.country_code
WHEN NOT MATCHED THEN INSERT VALUES (s.country_code, s.country_name, s.target_table);

MERGE INTO REF.COUNTRY_ALIASES t USING (
  SELECT * FROM VALUES
    ('USA','USA'), ('US','USA'), ('UNITED STATES','USA'),
    ('IND','IND'), ('IN','IND'), ('INDIA','IND'),
    ('AUS','AUS'), ('AU','AUS'), ('AUSTRALIA','AUS'),
    ('CAN','CAN'), ('CA','CAN'), ('CANADA','CAN'),
    ('PHL','PHL'), ('PH','PHL'), ('PHIL','PHL'), ('PHILIPPINES','PHL')
  AS s(alias, country_code)
) s ON t.alias = s.alias
WHEN NOT MATCHED THEN INSERT VALUES (s.alias, s.country_code);

MERGE INTO REF.TIERS t USING (
  SELECT * FROM VALUES ('SLV','Silver',1), ('GLD','Gold',2), ('PLT','Platinum',3)
  AS s(tier_code, tier_name, tier_rank)
) s ON t.tier_code = s.tier_code
WHEN NOT MATCHED THEN INSERT VALUES (s.tier_code, s.tier_name, s.tier_rank);

-- -----------------------------------------------------------------------------
-- Batch control: one row per inbound file
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS RAW.LOAD_BATCHES (
  load_batch_id      NUMBER        AUTOINCREMENT PRIMARY KEY,
  feed_type          VARCHAR(20)   NOT NULL,      -- MEMBER_PROFILE | REDEMPTION
  source_system      VARCHAR(50)   NOT NULL,      -- SKYPOINTS_SPEC | LEGACY_AUS | ...
  file_name          VARCHAR(500)  NOT NULL,
  file_date          DATE,                        -- business date parsed from file name
  status             VARCHAR(20)   DEFAULT 'RECEIVED' NOT NULL, -- RECEIVED|LOADED|FAILED
  landed_rows        NUMBER,
  staged_rows        NUMBER,
  rejected_rows      NUMBER,
  loaded_target_rows NUMBER,
  received_at        TIMESTAMP_NTZ DEFAULT CURRENT_TIMESTAMP() NOT NULL,
  completed_at       TIMESTAMP_NTZ,
  CONSTRAINT uq_load_batches_file UNIQUE (file_name)  -- informational in Snowflake; enforced in the loader
);

-- -----------------------------------------------------------------------------
-- RAW / LANDING — member profile. Every business column is VARCHAR on purpose:
-- a malformed value must never fail the load or be silently coerced
-- (the spec's own staging table lost DOB's leading zero: 03051985 -> 3051985).
-- Lengths are generous; the spec lengths are enforced as DQ rules in staging.
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS RAW.MEMBER_PROFILE_LANDING (
  load_batch_id      NUMBER        NOT NULL,
  file_name          VARCHAR(500)  NOT NULL,
  file_date          DATE,
  line_no            NUMBER        NOT NULL,   -- METADATA$FILE_ROW_NUMBER
  record_type        VARCHAR(5),               -- H | D | T
  member_name        VARCHAR(1000),
  member_id          VARCHAR(1000),
  enrollment_date    VARCHAR(100),
  last_flight_date   VARCHAR(100),
  tier_code          VARCHAR(100),
  agent_name         VARCHAR(1000),
  state              VARCHAR(100),
  country            VARCHAR(100),
  post_code          VARCHAR(100),
  date_of_birth      VARCHAR(100),
  is_active          VARCHAR(100),
  -- legacy country extracts only (see docs/data-quality-findings.md §3)
  source_system      VARCHAR(50)   DEFAULT 'SKYPOINTS_SPEC' NOT NULL,
  source_record_id   VARCHAR(100),
  member_type        VARCHAR(10),
  landed_at          TIMESTAMP_NTZ DEFAULT CURRENT_TIMESTAMP() NOT NULL
)
CLUSTER BY (file_date);

-- -----------------------------------------------------------------------------
-- RAW / LANDING — redemption JSON feed, kept as VARIANT
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS RAW.REDEMPTION_FEED_LANDING (
  load_batch_id      NUMBER        NOT NULL,
  file_name          VARCHAR(500)  NOT NULL,
  line_no            NUMBER        NOT NULL,
  payload            VARIANT       NOT NULL,
  landed_at          TIMESTAMP_NTZ DEFAULT CURRENT_TIMESTAMP() NOT NULL
);

-- -----------------------------------------------------------------------------
-- STAGING — typed + normalised + derived columns. Keeps full history,
-- including rejected rows (dq_status = 'REJECTED'), so targets are rebuildable.
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS STAGING.STG_MEMBER_PROFILE (
  load_batch_id      NUMBER        NOT NULL,
  file_name          VARCHAR(500)  NOT NULL,
  file_date          DATE,
  line_no            NUMBER        NOT NULL,
  source_system      VARCHAR(50)   NOT NULL,
  source_record_id   VARCHAR(100),
  key_strategy       VARCHAR(10)   NOT NULL,   -- MEMBER_ID | NAME
  member_key         VARCHAR(300),             -- business key used for "latest record wins"
  member_id          VARCHAR(18),
  member_name        VARCHAR(255),
  enrollment_date    DATE,
  last_flight_date   DATE,
  tier_code          VARCHAR(5),
  agent_name         VARCHAR(255),
  state_code         VARCHAR(5),
  country_raw        VARCHAR(100),
  country_code       VARCHAR(3),               -- resolved via REF.COUNTRY_ALIASES
  post_code          NUMBER(5,0),
  date_of_birth      DATE,
  is_active          VARCHAR(1),
  member_type        VARCHAR(1),               -- I | C (legacy IND extract)
  -- derived
  age                NUMBER(3,0),              -- full years at as_of_date
  days_since_flight  NUMBER,
  stale_member       BOOLEAN,                  -- days_since_flight > 90
  as_of_date         DATE          NOT NULL,
  dq_status          VARCHAR(10)   DEFAULT 'PENDING' NOT NULL, -- PENDING|VALID|WARN|REJECTED|DUPLICATE
  staged_at          TIMESTAMP_NTZ DEFAULT CURRENT_TIMESTAMP() NOT NULL
)
CLUSTER BY (member_key);

-- -----------------------------------------------------------------------------
-- CORE — one table per country. Identical structure; exactly one row per
-- member_key across ALL country tables ("latest record wins").
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS CORE.TABLE_INDIA (
  member_key         VARCHAR(300)  NOT NULL PRIMARY KEY,
  key_strategy       VARCHAR(10)   NOT NULL,
  member_id          VARCHAR(18),
  member_name        VARCHAR(255)  NOT NULL,
  enrollment_date    DATE          NOT NULL,
  last_flight_date   DATE,
  tier_code          VARCHAR(5),
  agent_name         VARCHAR(255),
  state_code         VARCHAR(5),
  country_code       VARCHAR(3)    NOT NULL,
  post_code          NUMBER(5,0),
  date_of_birth      DATE,
  is_active          VARCHAR(1),
  member_type        VARCHAR(1),
  age                NUMBER(3,0),
  stale_member       BOOLEAN,
  -- lineage: which record won
  source_system      VARCHAR(50)   NOT NULL,
  load_batch_id      NUMBER        NOT NULL,
  file_name          VARCHAR(500)  NOT NULL,
  file_date          DATE,
  line_no            NUMBER        NOT NULL,
  updated_at         TIMESTAMP_NTZ DEFAULT CURRENT_TIMESTAMP() NOT NULL
)
CLUSTER BY (member_key);

CREATE TABLE IF NOT EXISTS CORE.TABLE_USA         LIKE CORE.TABLE_INDIA;
CREATE TABLE IF NOT EXISTS CORE.TABLE_AUSTRALIA   LIKE CORE.TABLE_INDIA;
CREATE TABLE IF NOT EXISTS CORE.TABLE_CANADA      LIKE CORE.TABLE_INDIA;
CREATE TABLE IF NOT EXISTS CORE.TABLE_PHILIPPINES LIKE CORE.TABLE_INDIA;

-- Single join target for consumers (redemptions, BI).
CREATE OR REPLACE VIEW CORE.MEMBERS_CURRENT AS
  SELECT * FROM CORE.TABLE_USA
  UNION ALL SELECT * FROM CORE.TABLE_INDIA
  UNION ALL SELECT * FROM CORE.TABLE_AUSTRALIA
  UNION ALL SELECT * FROM CORE.TABLE_CANADA
  UNION ALL SELECT * FROM CORE.TABLE_PHILIPPINES;

-- -----------------------------------------------------------------------------
-- CORE — flattened redemptions, one row per txn_id (latest feed wins)
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS CORE.REDEMPTIONS (
  txn_id             VARCHAR(50)   NOT NULL PRIMARY KEY,
  member_id          VARCHAR(18)   NOT NULL,
  txn_date           DATE,
  partner            VARCHAR(100),
  miles_redeemed     NUMBER(12,0),
  status             VARCHAR(20),
  feed_date          DATE          NOT NULL,
  load_batch_id      NUMBER        NOT NULL,
  file_name          VARCHAR(500)  NOT NULL,
  updated_at         TIMESTAMP_NTZ DEFAULT CURRENT_TIMESTAMP() NOT NULL
)
CLUSTER BY (member_id, txn_date);

-- -----------------------------------------------------------------------------
-- DQ — one row per rule violation
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS DQ.DQ_ISSUES (
  issue_id           NUMBER        AUTOINCREMENT PRIMARY KEY,
  load_batch_id      NUMBER        NOT NULL,
  feed_type          VARCHAR(20)   NOT NULL,
  line_no            NUMBER,                   -- NULL for batch-level checks
  record_key         VARCHAR(300),
  column_name        VARCHAR(100),
  column_value       VARCHAR(1000),
  rule_code          VARCHAR(50)   NOT NULL,
  severity           VARCHAR(5)    NOT NULL,   -- ERROR | WARN
  message            VARCHAR(2000),
  detected_at        TIMESTAMP_NTZ DEFAULT CURRENT_TIMESTAMP() NOT NULL
);
