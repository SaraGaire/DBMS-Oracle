-- The verification query from the end of corpus/oracle/hr/hr_install.sql, for MariaDB.
-- Run as the user hr after `make install-hr` has loaded the schema. Prints the expected
-- ("provided") and actual row count of every HR table, then fails if any differ.

CREATE TEMPORARY TABLE install_check AS
SELECT 'regions' AS tbl, 5 AS provided, COUNT(1) AS actual FROM hr.regions
UNION ALL
SELECT 'countries', 25, COUNT(1) FROM hr.countries
UNION ALL
SELECT 'departments', 27, COUNT(1) FROM hr.departments
UNION ALL
SELECT 'locations', 23, COUNT(1) FROM hr.locations
UNION ALL
SELECT 'employees', 107, COUNT(1) FROM hr.employees
UNION ALL
SELECT 'jobs', 19, COUNT(1) FROM hr.jobs
UNION ALL
SELECT 'job_history', 10, COUNT(1) FROM hr.job_history;

SELECT tbl AS "Table", provided, actual FROM install_check;

DELIMITER //
BEGIN NOT ATOMIC
  IF (SELECT COUNT(*) FROM install_check WHERE provided <> actual) > 0 THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'HR install check failed: row counts differ';
  END IF;
  SELECT 'HR install check passed' AS result;
END//
DELIMITER ;
