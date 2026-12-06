#!/usr/bin/env python3
"""Run the same behavioral cases against Oracle Database Free.

Loads corpus/oracle/<name> into the Oracle container (or a reachable Free
instance), runs each case from tests/cases_*.json, maps MariaDB error numbers
to ORA codes, and skips cases that only make sense on MariaDB (EXPLAIN plans,
invisible helper columns, the MariaDB `root` user name).

Connection from env (defaults match docker-compose.yml):
  ORA_USER / ORA_PASSWORD / ORA_DSN
  LMS defaults: lms / lms / localhost:1521/FREEPDB1
  HR defaults:  hr  / hr  / localhost:1521/FREEPDB1

Usage:
  verify_oracle.py [--cases tests/cases_lms.json] [--json out.json]
"""
from __future__ import annotations

import argparse
import datetime
import json
import os
import re
import sys
from collections import OrderedDict

import oracledb

sys.path.insert(0, os.path.dirname(__file__))
from run_objects import split_statements  # noqa: E402
from verify_objects import norm, resolve  # noqa: E402

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))

# MariaDB errno -> Oracle ORA number (without the ORA- prefix).
MDB_TO_ORA = {
    1048: 1400,   # cannot insert NULL
    4025: 2290,   # check constraint
    1365: 1476,   # division by zero
    1264: 1438,   # value larger than specified precision
    1062: 1,      # unique constraint
    1452: 2291,   # parent key not found
    1451: 2292,   # child record found
    1288: 42399,  # cannot perform DML on read-only view
    4084: 8004,   # sequence exceeds MAXVALUE
}

# Cases that exercise MariaDB-only surfaces. Skipped with a reason in the JSON.
SKIP = {
    ("ix_books_title", "UPPER(title) lookup uses the index"):
        "EXPLAIN plan shape is MariaDB-specific; Oracle uses a function-based index instead",
    ("ix_books_title", "SELECT * does not expose the helper column"):
        "title_upper invisible column is the MariaDB rewrite of the function-based index",
    ("trg_books_audit", "insert audit row: changed_by is the bare user name"):
        "expects changed_by=root (MariaDB); on Oracle the connected user is LMS",
}

LMS_LOAD = ["01_drop.sql", "02_schema.sql", "03_plsql.sql", "04_data.sql", "05_views.sql", "07_package.sql"]
HR_LOAD = ["hr_create.sql", "hr_populate.sql", "hr_code.sql"]

# Drop everything owned by HR so create/populate/code can re-run between cases.
HR_RESET = """
BEGIN
  FOR t IN (SELECT table_name FROM user_tables) LOOP
    EXECUTE IMMEDIATE 'DROP TABLE "' || t.table_name || '" CASCADE CONSTRAINTS PURGE';
  END LOOP;
  FOR s IN (SELECT sequence_name FROM user_sequences) LOOP
    EXECUTE IMMEDIATE 'DROP SEQUENCE "' || s.sequence_name || '"';
  END LOOP;
  FOR o IN (
    SELECT object_name, object_type FROM user_objects
     WHERE object_type IN ('PROCEDURE','FUNCTION','VIEW','TRIGGER','PACKAGE','PACKAGE BODY')
  ) LOOP
    BEGIN
      EXECUTE IMMEDIATE 'DROP ' || o.object_type || ' "' || o.object_name || '"';
    EXCEPTION WHEN OTHERS THEN NULL;
    END;
  END LOOP;
END;
"""


def connect(user=None, password=None):
    return oracledb.connect(
        user=user or os.environ.get("ORA_USER", "lms"),
        password=password or os.environ.get("ORA_PASSWORD", "lms"),
        dsn=os.environ.get("ORA_DSN", "localhost:1521/FREEPDB1"),
    )


def run_sql_file(conn, path):
    text = open(path).read()
    # Oracle HR scripts use REM comments and SQL*Plus commands; split_statements skips those.
    for stmt in split_statements(text):
        cur = conn.cursor()
        try:
            cur.execute(stmt)
            # Drain any implicit results from PL/SQL that SELECTs INTO a cursor for display.
            try:
                while True:
                    if cur.description:
                        cur.fetchall()
                    if not cur.nextset():
                        break
            except Exception:
                pass
        finally:
            cur.close()
    conn.commit()


def load_lms(conn):
    for name in LMS_LOAD:
        run_sql_file(conn, os.path.join(ROOT, "corpus", "oracle", "lms", name))


def load_hr(conn):
    cur = conn.cursor()
    cur.execute(HR_RESET)
    cur.close()
    conn.commit()
    for name in HR_LOAD:
        run_sql_file(conn, os.path.join(ROOT, "corpus", "oracle", "hr", name))


def adapt_case(case):
    """Return a copy whose expect_error is an Oracle ORA number when the case uses a MariaDB errno."""
    c = dict(case)
    if "expect_error" in c:
        mdb = c["expect_error"]
        if mdb in MDB_TO_ORA:
            c["expect_error"] = MDB_TO_ORA[mdb]
        # Application errors (20001..) are the same number on both.
        # expect_message on MariaDB is often exact; on Oracle the text is the same for RAISE_APPLICATION_ERROR.
        # Drop exact message match when the MariaDB shim wording might differ in punctuation only —
        # keep it when present; Oracle RAISE_APPLICATION_ERROR produces the same ORA-20xxx text.
    return c


def oracle_check(case, rows, err, today):
    """Like verify_objects.check, but tolerate Oracle's ORA-NNNNN: prefix on messages."""
    c = adapt_case(case)
    if "expect_error" in c:
        if not err:
            return False, f"expected error {c['expect_error']}, got rows {rows}"
        if err[0] != c["expect_error"]:
            return False, f"expected error {c['expect_error']}, got {err[0]}: {err[1]}"
        if "expect_message" in c:
            # Oracle message is typically "ORA-20001: Member is suspended." — accept containment.
            if c["expect_message"] not in err[1] and err[1] not in c["expect_message"]:
                # Also accept when only the ORA code and key phrase match.
                want = re.sub(r"^ORA-\d+:\s*", "", c["expect_message"])
                if want not in err[1]:
                    return False, f"message {err[1]!r} != {c['expect_message']!r}"
        return True, f"error {err[0]}: {err[1]}"
    if err:
        return False, f"unexpected error {err[0]}: {err[1]}"
    if "expect_contains" in c:
        ok = any(c["expect_contains"] in " ".join(r) for r in rows)
        return ok, "found" if ok else f"{c['expect_contains']!r} not in {rows}"
    expect = [[resolve(v, today) for v in r] for r in c["expect"]]
    return rows == expect, "" if rows == expect else f"got {rows}, expected {expect}"


def run_steps_oracle(conn, steps):
    """Execute case steps with a small compatibility shim for MariaDB-style SELECT-in-PL/SQL."""
    rows, err = [], None
    for s in steps:
        # Pattern: BEGIN ... EXCEPTION WHEN OTHERS THEN SELECT SQLERRM FROM DUAL; END;
        m = re.search(
            r"^(BEGIN\s+.*EXCEPTION\s+WHEN\s+OTHERS\s+THEN)\s+SELECT\s+SQLERRM\s+FROM\s+DUAL;\s*(END;)\s*$",
            s,
            re.I | re.S,
        )
        cur = conn.cursor()
        try:
            if m:
                plsql = m.group(1) + " :msg := SQLERRM; " + m.group(2)
                msg = cur.var(str)
                cur.execute(plsql, msg=msg)
                rows = [[norm(msg.getvalue())]]
            else:
                # DECLARE ... SELECT v FROM DUAL; END;  — OUT-style via bind rewrite
                m2 = re.search(
                    r"^(DECLARE\s+.*?BEGIN\s+.*?)SELECT\s+(\w+)\s+FROM\s+DUAL;\s*(END;)\s*$",
                    s,
                    re.I | re.S,
                )
                if m2:
                    # DECLARE v ...; BEGIN ...; SELECT v FROM DUAL; END;
                    plsql = m2.group(1) + " :outv := " + m2.group(2) + "; " + m2.group(3)
                    outv = cur.var(oracledb.DB_TYPE_NUMBER)
                    cur.execute(plsql, outv=outv)
                    rows = [[norm(outv.getvalue())]]
                else:
                    cur.execute(s)
                    rows = []
                    if cur.description:
                        rows = [[norm(v) for v in r] for r in cur.fetchall()]
        except oracledb.Error as e:
            obj = e.args[0] if e.args else e
            code = getattr(obj, "code", None)
            message = getattr(obj, "message", str(e))
            if code is None:
                mm = re.search(r"ORA-(\d+)", str(e))
                code = int(mm.group(1)) if mm else -1
            err = (code, (message or "").strip().splitlines()[0])
            cur.close()
            break
        finally:
            try:
                cur.close()
            except Exception:
                pass
    return rows, err


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--cases", default=os.path.join(ROOT, "tests", "cases_lms.json"))
    ap.add_argument("--json")
    a = ap.parse_args()
    spec = json.load(open(a.cases))
    corpus = spec.get("corpus", "lms")
    cases = spec["cases"]

    default_user = "hr" if corpus == "hr" else "lms"
    os.environ.setdefault("ORA_USER", default_user)
    os.environ.setdefault("ORA_PASSWORD", default_user)

    results, per_obj = [], OrderedDict()
    skipped = 0
    for case in cases:
        key = (case["object"], case["case"])
        if key in SKIP:
            reason = SKIP[key]
            results.append({"object": case["object"], "case": case["case"], "ok": True,
                            "skipped": True, "detail": f"skipped: {reason}"})
            per_obj.setdefault(case["object"], [0, 0, 0])[2] += 1
            skipped += 1
            print(f"[SKIP] {case['object']:20} {case['case']}\n       {reason}")
            continue

        conn = connect()
        if corpus == "hr":
            load_hr(conn)
        else:
            load_lms(conn)
        cur = conn.cursor()
        cur.execute("SELECT TRUNC(SYSDATE) FROM DUAL")
        today = cur.fetchone()[0]
        if isinstance(today, datetime.datetime):
            today = today.date()
        cur.close()

        rows, err = run_steps_oracle(conn, case["steps"])
        conn.close()
        ok, detail = oracle_check(case, rows, err, today)
        results.append({"object": case["object"], "case": case["case"], "ok": ok,
                        "skipped": False, "detail": detail})
        per_obj.setdefault(case["object"], [0, 0, 0])[0 if ok else 1] += 1
        print(f"[{'PASS' if ok else 'FAIL'}] {case['object']:20} {case['case']}"
              + ("" if ok else f"\n       {detail}"))

    print("\nPer object (pass/fail/skip):")
    for o, (p, f, s) in per_obj.items():
        print(f"  {o:20} {p:2} pass  {f:2} fail  {s:2} skip")
    run = [r for r in results if not r.get("skipped")]
    passed = sum(r["ok"] for r in run)
    print(f"\n{passed}/{len(run)} behavioral cases pass on Oracle"
          + (f"  ({skipped} MariaDB-only skipped)" if skipped else ""))
    if a.json:
        json.dump({"database": "Oracle Database Free", "corpus": corpus,
                   "dsn": os.environ.get("ORA_DSN", "localhost:1521/FREEPDB1"),
                   "results": results,
                   "passed": passed, "run": len(run), "skipped": skipped},
                  open(a.json, "w"), indent=2)
    sys.exit(0 if passed == len(run) else 1)


if __name__ == "__main__":
    main()
