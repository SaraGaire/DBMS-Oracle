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
rem   hr_uninstall.sql 
rem
rem DESCRIPTION
rem   This script removes the HR (Human Resources) schema.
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
rem   new script for HR schema removal
rem
rem SCHEMA DEPENDENCIES AND REQUIREMENTS
rem 
rem
rem UNINSTALL INSTRUCTIONS
rem   If you have installed the HR sample schema, you can remove it by 
rem   running the hr_uninstall.sql script
rem
rem NOTES
rem   Run as privileged user with rights to create another user (SYSTEM, 
rem   ADMIN, etc.)
rem 
rem --------------------------------------------------------------------------

-- MariaDB 11.8 port (sql_mode=ORACLE): every change is marked '-- MIGRATION:'.

SET ECHO OFF

-- Exit setup script on any error
WHENEVER SQLERROR EXIT SQL.SQLCODE


REM =======================================================
REM cleanup HR schema, if found
REM Use PL/SQL to avoid "user does not exist" error
REM =======================================================

-- MIGRATION: DROP USER HR CASCADE inside a PL/SQL block that ignores ORA-01918 -> two
--   statements with IF EXISTS. The schema is a separate database in MariaDB, so it is
--   dropped on its own.
DROP DATABASE IF EXISTS hr;
DROP USER IF EXISTS hr;

-- MIGRATION: 'disconnect' is a SQL*Plus command; the loader closes the session itself.
