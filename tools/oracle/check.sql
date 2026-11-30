-- Checks the schema of the user it runs as, after the original Oracle code was loaded.
-- Prints every object with its status, any compile errors, disabled triggers and
-- the row count of every table. Exits with an error if anything did not compile.
--
--   docker exec -i lms-oracle sqlplus -S -L lms/lms@//localhost/FREEPDB1 @/tools/check.sql

SET PAGESIZE 200 LINESIZE 120 FEEDBACK OFF TRIMSPOOL ON TRIMOUT ON VERIFY OFF
SET SERVEROUTPUT ON
WHENEVER SQLERROR EXIT FAILURE

COLUMN schema_name FORMAT A12
SELECT USER AS schema_name FROM dual;

COLUMN object_type FORMAT A20
COLUMN object_name FORMAT A30
COLUMN status      FORMAT A8
PROMPT
PROMPT Objects
SELECT object_type, object_name, status
  FROM user_objects
 WHERE object_name NOT LIKE 'SYS\_%' ESCAPE '\'
   AND object_type <> 'LOB'
 ORDER BY object_type, object_name;

PROMPT
PROMPT Objects by type
SELECT object_type, COUNT(*) AS total
  FROM user_objects
 WHERE object_name NOT LIKE 'SYS\_%' ESCAPE '\'
   AND object_type <> 'LOB'
 GROUP BY object_type
 ORDER BY object_type;

COLUMN constraint_type FORMAT A15
PROMPT
PROMPT Constraints by type (P primary key, R foreign key, U unique, C check or not null)
SELECT constraint_type, COUNT(*) AS total
  FROM user_constraints
 WHERE table_name NOT LIKE 'BIN$%'
 GROUP BY constraint_type
 ORDER BY constraint_type;

COLUMN trigger_name FORMAT A30
PROMPT
PROMPT Disabled triggers
SELECT trigger_name, status FROM user_triggers WHERE status <> 'ENABLED';

COLUMN name FORMAT A30
COLUMN type FORMAT A15
COLUMN text FORMAT A60
PROMPT
PROMPT Compile errors (there should be none)
SELECT name, type, line, text FROM user_errors ORDER BY name, sequence;

PROMPT
PROMPT Rows per table
DECLARE
  n NUMBER;
BEGIN
  FOR t IN (SELECT table_name FROM user_tables ORDER BY table_name) LOOP
    EXECUTE IMMEDIATE 'SELECT COUNT(*) FROM "' || t.table_name || '"' INTO n;
    DBMS_OUTPUT.PUT_LINE(RPAD(t.table_name, 22) || n);
  END LOOP;
END;
/

DECLARE
  n_invalid NUMBER;
  n_errors  NUMBER;
BEGIN
  SELECT COUNT(*) INTO n_invalid FROM user_objects WHERE status <> 'VALID';
  SELECT COUNT(*) INTO n_errors  FROM user_errors;
  DBMS_OUTPUT.PUT_LINE(CHR(10) || 'Result: ' || n_invalid || ' invalid objects, ' || n_errors || ' compile errors');
  IF n_invalid + n_errors > 0 THEN
    RAISE_APPLICATION_ERROR(-20001, 'Some objects did not compile.');
  END IF;
END;
/
EXIT
