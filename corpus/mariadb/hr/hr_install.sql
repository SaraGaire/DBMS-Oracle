rem
rem Copyright (c) 2023 Oracle
rem
rem Permission is hereby granted, free of charge, to any person obtaining a
rem copy of this software and associated documentation files (the "Software"),
rem to deal in the Software without restriction, including without limitation
rem the rights to use, copy, modify, merge, publish, distribute, sublicense,
rem and/or sell copies of the Software, and to permit persons to whom the
rem Software is furnished to do so, subject to the following conditions:
rem
rem The above copyright notice and this permission notice shall be included in
rem all copies or substantial portions rem of the Software.
rem
rem THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
rem IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
rem FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL
rem THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
rem LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING
rem FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER
rem DEALINGS IN THE SOFTWARE.
rem
rem NAME
rem   hr_install.sql - Main installation script for HR schema creation
rem
rem DESCRIPTION
rem   HR (Human Resources) is a small sample schema resembling an HR department
rem
rem SCHEMA VERSION
rem   21
rem
rem RELEASE DATE
rem   03-FEB-2022
rem
rem SUPPORTED with DB VERSIONS
rem   19c and higher
rem
rem MAJOR CHANGES IN THIS RELEASE
rem   new script for HR installation
rem
rem SCHEMA DEPENDENCIES AND REQUIREMENTS
rem  This script calls hr_create.sql, hr_populate.sql, hr_code.sql
rem 
rem INSTALL INSTRUCTIONS
rem   1. Run as privileged user with rights to create another user
rem      (SYSTEM, ADMIN, etc.)
rem   2. Run this script to create the HR (Human Resources) schema
rem   3. You are prompted for
rem      a. password - enter an Oracle Database compliant password
rem      b. tablespace - if you do not enter a tablespace, the default
rem         tablespace is used
rem      c. whether you would like to overwrite the existing schema,
rem         if it is already present in the database
rem
rem UNINSTALL INSTRUCTIONS
rem   If you have installed the HR sample schema, you can remove it by running
rem   the hr_uninstall.sql script
rem
rem NOTES
rem   Run as privileged user with rights to create another user
rem   (SYSTEM, ADMIN, etc.)
rem
rem --------------------------------------------------------------------------

-- MariaDB 11.8 port (sql_mode=ORACLE): every change is marked '-- MIGRATION:'.
-- Run as root (make install-hr). See docs/COMPATIBILITY_MATRIX.md (HR section).

SET ECHO OFF
SET VERIFY OFF
SET HEADING OFF
SET FEEDBACK OFF

-- Exit setup script on any error
WHENEVER SQLERROR EXIT SQL.SQLCODE

rem =======================================================
rem Install descriptions
rem =======================================================

PROMPT
PROMPT Thank you for installing the Oracle Human Resources Sample Schema.
PROMPT This installation script will automatically exit your database session
PROMPT at the end of the installation or if any error is encountered.
PROMPT The entire installation will be logged into the 'hr_install.log' log file.
PROMPT

rem =======================================================
rem Log installation process
rem =======================================================

SPOOL hr_install.log


-- MIGRATION: the three prompts (ACCEPT pass, tbs, overwrite_schema) are removed. The mariadb
--   client has no ACCEPT or '&' substitution variables. The password is a fixed local test
--   password, MariaDB has no tablespaces, and "overwrite" keeps its default answer YES
--   (DROP ... IF EXISTS below).
-- MIGRATION: an Oracle user is also its schema. In MariaDB the schema is a database, so the
--   HR user becomes a database 'hr' plus a user 'hr' granted on it.

DROP DATABASE IF EXISTS hr;
DROP USER IF EXISTS hr;

-- MIGRATION: utf8mb4_nopad_bin compares text like VARCHAR2 (binary, no blank padding).
CREATE DATABASE hr COLLATE utf8mb4_nopad_bin;

CREATE USER hr IDENTIFIED BY 'hr';

-- MIGRATION: the 9 Oracle system privileges -> ALL on the hr database. That covers tables,
--   views, sequences, procedures and triggers. Synonyms, materialized views and object types
--   do not exist in MariaDB, and HR does not use them.
GRANT ALL PRIVILEGES ON hr.* TO hr;

-- MIGRATION: ALTER SESSION SET CURRENT_SCHEMA=HR -> connect to the database 'hr'.
--   NLS_LANGUAGE/NLS_TERRITORY -> lc_time_names, set at the top of hr_populate.sql (probe D5).

-- MIGRATION: @@hr_create.sql, @@hr_populate.sql, @@hr_code.sql are not run from here. The
--   mariadb client cannot run SQL*Plus scripts ('/' terminators, '@@'), so the Makefile loads
--   them with tools/run_objects.py, as the user hr, after this script:
--     make install-hr
--   which then runs the verification query of the original script (tools/mariadb/hr_install_check.sql).
