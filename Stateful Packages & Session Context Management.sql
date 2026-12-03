-- =====================================================================
-- MODULE 06 (MySQL 8 / MySQL Workbench version)
-- Session context with getter/setter API.
-- MySQL has no packages and no PRAGMA SERIALLY_REUSABLE. The same ideas:
--   * package variables      -> session variables (@ctx_...), per connection
--   * getter / setter API    -> stored function / procedure
--   * init section           -> defaults applied in the getters (IFNULL)
--   * SERIALLY_REUSABLE      -> run_with_context(): set, do work, ALWAYS clear
-- Run all: Ctrl+Shift+Enter. Safe to re-run.
-- =====================================================================
CREATE DATABASE IF NOT EXISTS plsql_capstone;
USE plsql_capstone;

-- ---------- 0. CLEAN UP ----------------------------------------------
DROP PROCEDURE IF EXISTS set_batch_context;
DROP PROCEDURE IF EXISTS clear_batch_context;
DROP PROCEDURE IF EXISTS run_with_context;
DROP PROCEDURE IF EXISTS try_set_null_batch;
DROP FUNCTION  IF EXISTS get_active_batch_id;
DROP FUNCTION  IF EXISTS get_max_retries;

-- ---------- 1. API ----------------------------------------------------
DELIMITER $$

CREATE PROCEDURE set_batch_context (IN p_batch_id BIGINT, IN p_max_retries INT)
BEGIN
  IF p_batch_id IS NULL THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'batch_id must not be NULL';
  END IF;
  SET @ctx_batch_id    = p_batch_id;
  SET @ctx_max_retries = IFNULL(p_max_retries, 3);
END$$

CREATE PROCEDURE clear_batch_context ()
BEGIN
  SET @ctx_batch_id    = NULL;
  SET @ctx_max_retries = NULL;
END$$

CREATE FUNCTION get_active_batch_id () RETURNS BIGINT NO SQL
  RETURN @ctx_batch_id$$

-- default of 3 plays the role of the package initialization section
CREATE FUNCTION get_max_retries () RETURNS INT NO SQL
  RETURN IFNULL(@ctx_max_retries, 3)$$

-- "Serially reusable" pattern: context exists only for the duration of this call
CREATE PROCEDURE run_with_context (IN p_batch_id BIGINT, IN p_max_retries INT)
BEGIN
  DECLARE EXIT HANDLER FOR SQLEXCEPTION
  BEGIN
    CALL clear_batch_context();      -- reset even when the work fails
    RESIGNAL;
  END;

  CALL set_batch_context(p_batch_id, p_max_retries);

  -- ... the real work goes here; it reads the context through the getters ...
  SELECT get_active_batch_id() AS inside_batch_id,
         get_max_retries()     AS inside_max_retries;

  CALL clear_batch_context();
END$$

-- test helper: shows the error message instead of stopping the script
CREATE PROCEDURE try_set_null_batch ()
BEGIN
  DECLARE v_msg TEXT;
  DECLARE EXIT HANDLER FOR SQLSTATE '45000'
  BEGIN
    GET DIAGNOSTICS CONDITION 1 v_msg = MESSAGE_TEXT;
    SELECT CONCAT('Caught: ', v_msg) AS result;
  END;
  CALL set_batch_context(NULL, 3);
  SELECT 'Unexpected: no error' AS result;
END$$

DELIMITER ;

-- ---------- 2. TESTS --------------------------------------------------
-- start from a clean session
CALL clear_batch_context();

-- T1: reusable pattern, context visible inside the call (expect 501 / 7)
CALL run_with_context(501, 7);

-- T2: the next statement, after the call (expect NULL / 3 = context was reset)
SELECT get_active_batch_id() AS batch_id, get_max_retries() AS max_retries;

-- T3: normal session state, set it
CALL set_batch_context(501, 7);

-- T4: a separate statement still sees it (expect 501 / 7 = persists for the connection)
SELECT get_active_batch_id() AS batch_id, get_max_retries() AS max_retries;

-- T5: getters can be used inside SQL (expect 8)
SELECT get_max_retries() + 1 AS retries_plus_one;

-- T6: clear it again (expect NULL / 3)
CALL clear_batch_context();
SELECT get_active_batch_id() AS batch_id, get_max_retries() AS max_retries;

-- T7: validation (expect "Caught: batch_id must not be NULL")
CALL try_set_null_batch();
