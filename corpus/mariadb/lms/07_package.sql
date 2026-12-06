-- =============================================================
-- Library Management System - MariaDB 11.8 (sql_mode=ORACLE)
-- 07_package.sql : package LMS_CIRCULATION (desk operations)
-- Groups what the circulation desk needs in one package:
--   * member_label        : how a member is shown at the desk
--   * open_loan_count     : open loans of a member
--   * top_borrower        : member with the most loans
--   * overdue_list        : open loans past their due date
--   * renew_loan          : extend an open loan that is not overdue
--   * renewals_this_session : renewals done in this session (package state)
-- Run after 05_views.sql.
-- =============================================================

CREATE OR REPLACE PACKAGE lms_circulation AS
  -- MIGRATION: a package spec may only declare routines (K1-K3). The public
  -- constant c_renew_days is now the default of renew_loan's p_days, and the
  -- public exception e_not_renewable is gone: callers test the error number
  -- (SQLCODE 20102, see 00_compat.sql) instead of WHEN lms_circulation.e_not_renewable.

  FUNCTION member_label (p_member_id IN members.member_id%TYPE) RETURN VARCHAR2;
  FUNCTION open_loan_count (p_member_id IN members.member_id%TYPE) RETURN NUMBER;
  FUNCTION top_borrower RETURN NUMBER;
  FUNCTION overdue_list RETURN VARCHAR2;

  -- MIGRATION: no overloading in packages (K4). One procedure with a DEFAULT
  -- replaces both; calls with one or two arguments stay the same.
  PROCEDURE renew_loan (p_loan_id IN loans.loan_id%TYPE, p_days IN NUMBER DEFAULT 14);

  FUNCTION renewals_this_session RETURN NUMBER;
END lms_circulation;
/

CREATE OR REPLACE PACKAGE BODY lms_circulation AS

  -- Package state: kept for the whole session.
  g_renewals NUMBER := 0;

  -- Private: not in the spec, so only this body can call it.
  FUNCTION is_overdue (p_loan IN loans%ROWTYPE) RETURN BOOLEAN IS
  BEGIN
    RETURN p_loan.return_date IS NULL AND p_loan.due_date < TRUNC(SYSDATE);
  END is_overdue;

  FUNCTION member_label (p_member_id IN members.member_id%TYPE) RETURN VARCHAR2 IS
    v_label VARCHAR2(30);
  BEGIN
    SELECT DECODE(member_type, 'STUDENT', 'Student', 'FACULTY', 'Faculty', 'Public')
        || DECODE(status, 'SUSPENDED', ' (suspended)', NULL)
      INTO v_label
      FROM members WHERE member_id = p_member_id;
    RETURN v_label;
  EXCEPTION
    WHEN NO_DATA_FOUND THEN
      RETURN NULL;
  END member_label;

  FUNCTION open_loan_count (p_member_id IN members.member_id%TYPE) RETURN NUMBER IS
    v_count NUMBER;
  BEGIN
    SELECT COUNT(*) INTO v_count
      FROM loans
     WHERE member_id = p_member_id
       AND return_date IS NULL;
    RETURN v_count;
  END open_loan_count;

  FUNCTION top_borrower RETURN NUMBER IS
    v_member_id NUMBER;
  BEGIN
    SELECT member_id INTO v_member_id
      FROM (SELECT member_id, COUNT(*) AS loans_taken
              FROM loans
             GROUP BY member_id
             ORDER BY COUNT(*) DESC, member_id)
     WHERE ROWNUM = 1;
    RETURN v_member_id;
  EXCEPTION
    WHEN NO_DATA_FOUND THEN
      RETURN NULL;
  END top_borrower;

  FUNCTION overdue_list RETURN VARCHAR2 IS
    -- MIGRATION: no cursors at package level (K6); declared where it is used.
    CURSOR c_overdue IS
      SELECT loan_id
        FROM loans
       WHERE return_date IS NULL
         AND due_date < TRUNC(SYSDATE)
       ORDER BY loan_id;
    v_list VARCHAR2(4000);
  BEGIN
    FOR r IN c_overdue LOOP
      v_list := v_list || CASE WHEN v_list IS NOT NULL THEN ', ' END || r.loan_id;
    END LOOP;
    RETURN v_list;
  END overdue_list;

  PROCEDURE renew_loan (p_loan_id IN loans.loan_id%TYPE, p_days IN NUMBER DEFAULT 14) IS
    v_loan loans%ROWTYPE;
  BEGIN
    SELECT * INTO v_loan FROM loans WHERE loan_id = p_loan_id;

    IF v_loan.return_date IS NOT NULL THEN
      RAISE_APPLICATION_ERROR(-20101, 'Loan already returned.');
    END IF;
    IF is_overdue(v_loan) THEN
      RAISE_APPLICATION_ERROR(-20102, 'Overdue loans cannot be renewed.');
    END IF;
    IF p_days IS NULL OR p_days <= 0 THEN
      RAISE_APPLICATION_ERROR(-20104, 'Renewal period must be positive.');
    END IF;

    -- MIGRATION: DATE + n does not add days (F3b); ADDDATE does.
    UPDATE loans
       SET due_date = ADDDATE(due_date, p_days)
     WHERE loan_id = p_loan_id;

    g_renewals := g_renewals + 1;
  EXCEPTION
    WHEN NO_DATA_FOUND THEN
      RAISE_APPLICATION_ERROR(-20103, 'Loan not found.');
  END renew_loan;

  FUNCTION renewals_this_session RETURN NUMBER IS
  BEGIN
    RETURN g_renewals;
  END renewals_this_session;

END lms_circulation;
/
