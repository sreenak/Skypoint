-- =============================================================================
-- SkyPoints — 05_country_split.sql
-- STAGING -> per-country CORE tables, "latest record wins".
--
-- Rule: a member (member_key) exists in exactly ONE country table — the
-- country of their latest accepted record. Ordering is total & deterministic:
--     file_date DESC, last_flight_date DESC NULLS LAST, load_batch_id DESC, line_no DESC
--
-- Approach (idempotent, safe for re-runs and out-of-order files):
--   1. Keys touched by this batch.
--   2. For those keys, pick the winner from ALL accepted staging history
--      (not just this batch) — so an older file loaded late cannot overwrite
--      a newer record.
--   3. In one transaction: delete those keys from every country table, insert
--      each winner into its own country's table. A member who moved from IND
--      to USA disappears from TABLE_INDIA and appears in TABLE_USA atomically.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- Static version for one country (readable reference of the logic)
-- -----------------------------------------------------------------------------
-- SET BATCH_ID = <load_batch_id>;
--
-- CREATE OR REPLACE TEMPORARY TABLE WINNERS AS
-- SELECT s.*
-- FROM STAGING.STG_MEMBER_PROFILE s
-- WHERE s.dq_status IN ('VALID', 'WARN')
--   AND s.member_key IN (SELECT member_key FROM STAGING.STG_MEMBER_PROFILE
--                        WHERE load_batch_id = $BATCH_ID AND dq_status IN ('VALID','WARN'))
-- QUALIFY ROW_NUMBER() OVER (
--           PARTITION BY s.member_key
--           ORDER BY s.file_date DESC, s.last_flight_date DESC NULLS LAST,
--                    s.load_batch_id DESC, s.line_no DESC) = 1;
--
-- BEGIN;
--   DELETE FROM CORE.TABLE_INDIA WHERE member_key IN (SELECT member_key FROM WINNERS);
--   INSERT INTO CORE.TABLE_INDIA (...) SELECT ... FROM WINNERS WHERE country_code = 'IND';
--   -- ...repeat for every country...
-- COMMIT;

-- -----------------------------------------------------------------------------
-- Generic stored procedure: loops over REF.COUNTRIES so adding a country is a
-- data change (one REF row + one CREATE TABLE ... LIKE), not a code change.
-- -----------------------------------------------------------------------------
CREATE OR REPLACE PROCEDURE CORE.SPLIT_MEMBERS_BY_COUNTRY(BATCH_ID NUMBER)
RETURNS VARCHAR
LANGUAGE SQL
EXECUTE AS CALLER
AS
$$
DECLARE
  c_countries CURSOR FOR SELECT country_code, target_table FROM REF.COUNTRIES;
  v_moved     NUMBER DEFAULT 0;
  v_loaded    NUMBER DEFAULT 0;
BEGIN
  CREATE OR REPLACE TEMPORARY TABLE WINNERS AS
  SELECT s.*
  FROM STAGING.STG_MEMBER_PROFILE s
  WHERE s.dq_status IN ('VALID', 'WARN')
    AND s.member_key IN (SELECT member_key FROM STAGING.STG_MEMBER_PROFILE
                         WHERE load_batch_id = :BATCH_ID AND dq_status IN ('VALID', 'WARN'))
  QUALIFY ROW_NUMBER() OVER (
            PARTITION BY s.member_key
            ORDER BY s.file_date DESC, s.last_flight_date DESC NULLS LAST,
                     s.load_batch_id DESC, s.line_no DESC) = 1;

  -- Members whose current country differs from the winner's (for audit/metrics)
  SELECT COUNT(*) INTO :v_moved
  FROM WINNERS w JOIN CORE.MEMBERS_CURRENT m ON m.member_key = w.member_key
  WHERE m.country_code <> w.country_code;

  BEGIN TRANSACTION;

  FOR c IN c_countries DO
    LET tbl VARCHAR := c.target_table;
    LET cc  VARCHAR := c.country_code;

    -- EXECUTE IMMEDIATE takes a variable, not an expression
    LET del_sql VARCHAR := 'DELETE FROM ' || tbl || ' WHERE member_key IN (SELECT member_key FROM WINNERS)';
    EXECUTE IMMEDIATE :del_sql;

    LET ins_sql VARCHAR :=
      'INSERT INTO ' || tbl || ' (member_key, key_strategy, member_id, member_name, enrollment_date,
         last_flight_date, tier_code, agent_name, state_code, country_code, post_code, date_of_birth,
         is_active, member_type, age, stale_member, source_system, load_batch_id, file_name,
         file_date, line_no, updated_at)
       SELECT member_key, key_strategy, member_id, member_name, enrollment_date,
         last_flight_date, tier_code, agent_name, state_code, country_code, post_code, date_of_birth,
         is_active, member_type, age, stale_member, source_system, load_batch_id, file_name,
         file_date, line_no, CURRENT_TIMESTAMP()
       FROM WINNERS WHERE country_code = ''' || cc || '''';
    EXECUTE IMMEDIATE :ins_sql;
  END FOR;

  COMMIT;

  SELECT COUNT(*) INTO :v_loaded FROM WINNERS;

  UPDATE RAW.LOAD_BATCHES
  SET loaded_target_rows = :v_loaded, status = 'LOADED', completed_at = CURRENT_TIMESTAMP()
  WHERE load_batch_id = :BATCH_ID;

  RETURN 'winners=' || v_loaded || ', moved_country=' || v_moved;
EXCEPTION
  WHEN OTHER THEN
    ROLLBACK;
    UPDATE RAW.LOAD_BATCHES SET status = 'FAILED' WHERE load_batch_id = :BATCH_ID;
    RAISE;
END;
$$;

-- CALL CORE.SPLIT_MEMBERS_BY_COUNTRY($BATCH_ID);

-- -----------------------------------------------------------------------------
-- Post-load invariant checks (should always return 0 rows)
-- -----------------------------------------------------------------------------
-- A member must not exist in two country tables
SELECT member_key, COUNT(*) AS tables
FROM CORE.MEMBERS_CURRENT
GROUP BY member_key
HAVING COUNT(*) > 1;

-- A row must sit in the table that matches its country_code
SELECT 'TABLE_INDIA' AS tbl, member_key FROM CORE.TABLE_INDIA WHERE country_code <> 'IND'
UNION ALL SELECT 'TABLE_USA', member_key FROM CORE.TABLE_USA WHERE country_code <> 'USA'
UNION ALL SELECT 'TABLE_AUSTRALIA', member_key FROM CORE.TABLE_AUSTRALIA WHERE country_code <> 'AUS'
UNION ALL SELECT 'TABLE_CANADA', member_key FROM CORE.TABLE_CANADA WHERE country_code <> 'CAN'
UNION ALL SELECT 'TABLE_PHILIPPINES', member_key FROM CORE.TABLE_PHILIPPINES WHERE country_code <> 'PHL';

-- -----------------------------------------------------------------------------
-- Nightly refresh: Age and Stale_Member drift with time even without new data
-- -----------------------------------------------------------------------------
-- UPDATE CORE.TABLE_INDIA
-- SET age = REF.AGE_IN_YEARS(date_of_birth, CURRENT_DATE()),
--     stale_member = DATEDIFF('day', COALESCE(last_flight_date, enrollment_date), CURRENT_DATE()) > 90;
-- (looped over REF.COUNTRIES by the task in 07_orchestration.sql)
