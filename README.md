# Can Oracle PL/SQL run on MariaDB?

MariaDB's `sql_mode=ORACLE` accepts a large subset of PL/SQL. This repository takes two real Oracle schemas, runs them on MariaDB, and records exactly what worked untouched, what needed a change, and what has no equivalent. Every claim is checked by running code: on MariaDB 11.8 and 13.0, and the same test cases on Oracle Database Free.

**The finding that matters most:** with only `sql_mode=ORACLE` switched on, **7 of 85 LMS cases and 6 of 57 HR cases return a wrong answer with no error**. An empty string is not treated as NULL, `'student'` and `'STUDENT'` compare equal, and a number that is too large is silently cut down. Four server settings in [`config/mariadb-oracle.cnf`](config/mariadb-oracle.cnf) fix all of them. Date arithmetic that does not count days can only be fixed in the code.

```sh
make setup && make mariadb && make check && make check-hr
```

That loads the migrated schemas into MariaDB 11.8 and 13.0 and runs every verification case. Expect `85/85` and `57/57`.

**Versions:** developed against **MariaDB 11.8.9 LTS**, cross-checked on **MariaDB 13.0.2**. Oracle side: **Oracle Database Free 23ai** (`gvenzl/oracle-free:23.26.3-slim`).

## Results at a glance

| | LMS | HR |
|---|---|---|
| Schema objects | 40 | 32 |
| Run on MariaDB without any change | 29 | 16 |
| Needed a change | 11 | 15 |
| No MariaDB equivalent | 0 | 1 |
| Statements that load, unchanged Oracle code | 75 of 125 | 7 of 95 |
| Statements that load, migrated code | 143 of 143 | 54 of 54 |
| Cases passing (MariaDB 11.8 and 13.0) | 85 / 85 | 57 / 57 |
| Cases passing on Oracle Database Free | 82 / 82 (3 MariaDB-only skipped) | 57 / 57 |
| Wrong answers with only `sql_mode=ORACLE` | 7 | 6 |

![What happened to each schema object](docs/charts/objects.svg)

![Verification cases that pass on each engine and setting](docs/charts/cases.svg)

![Silent wrong answers by the setting that fixes them](docs/charts/silent.svg)

The charts are drawn from `results/` by `make charts`.

## How it works

### The workflow

The Oracle code stays as it is in `corpus/oracle/`. Each step either runs that code or runs the migrated copy in `corpus/mariadb/`, and saves what happened in `results/`. The docs only cite those saved results.

```mermaid
flowchart TD
    O["corpus/oracle/<br/>original Oracle code"]

    subgraph ORA ["Oracle Database Free"]
        OL["make oracle-load<br/>load with SQL*Plus"] --> OC["make oracle-check<br/>0 invalid objects, row counts"]
    end

    subgraph MDB ["MariaDB 11.8 and 13.0"]
        B["1. make baseline<br/>unchanged code, plain sql_mode=ORACLE"] --> P["2. make probe<br/>132 one-feature probes"]
        P --> M["3. migrate<br/>smallest change + MIGRATION comment"]
        M --> L["make load<br/>corpus/mariadb/"]
        L --> V["4. make verify / verify-latest<br/>85 + 57 cases"]
        L --> N["make verify-naive<br/>only sql_mode=ORACLE"]
    end

    T["tests/cases_*.json<br/>the same cases for both engines"]
    VO["5. make oracle-verify<br/>same cases on Oracle"]

    O --> OL
    O --> B
    M --> D["make diff<br/>results/diffs/"]
    T --> V
    T --> N
    T --> VO
    OC --> VO
    V --> R["results/"]
    N --> R
    VO --> R
    D --> R
    R --> C["make charts<br/>docs/charts/"]
    R --> DOC["docs/<br/>matrix, silent differences, guide"]
```

The five steps of the method:

1. Load the unchanged Oracle files under plain `sql_mode=ORACLE` (`make baseline`) and record what fails.
2. Isolate each failure with a one-feature probe (`make probe`, 132 probes).
3. Make the smallest change that works, with a `-- MIGRATION:` comment naming what and why. Shared built-ins go in `00_compat.sql` / `hr_compat.sql`.
4. Verify on MariaDB 11.8 and 13.0 with object-level cases (`make check`, `make check-hr`), including the naive settings that expose silent wrong answers.
5. Run the same cases on Oracle Database Free (`make oracle-verify`), so "matches Oracle" is checked on a second engine, not only read in the documentation.

### The environment

`docker compose` starts every database. The Python tools connect from the host.

```mermaid
flowchart LR
    subgraph HOST ["Your machine: make + Python 3"]
        RO["run_objects.py<br/>loads .sql files"]
        VE["verify_objects.py<br/>MariaDB cases"]
        VR["verify_oracle.py<br/>Oracle cases"]
        PF["probe_features.py<br/>feature probes"]
    end

    subgraph DC ["docker compose"]
        M1[("lms-mariadb<br/>MariaDB 11.8, port 3307<br/>pinned target")]
        M2[("lms-mariadb-13<br/>MariaDB 13.0, port 3308<br/>version watch")]
        M3[("lms-mariadb-configured<br/>MariaDB 11.8, port 3309<br/>with mariadb-oracle.cnf")]
        OR[("lms-oracle<br/>Oracle Free, port 1521<br/>original code")]
    end

    RO --> M1
    VE --> M1
    VE --> M2
    VE --> M3
    PF --> M1
    PF --> M2
    VR --> OR
```

`make mariadb` starts only the two test servers, which is all `make check` needs. `make up` starts all four. The Oracle image is large and takes a few minutes to start the first time.

The same checks run on every push in GitHub Actions ([`.github/workflows/verify.yml`](.github/workflows/verify.yml)): the MariaDB cases on 11.8 and 13.0, and the Oracle load, check and cases.

## The two schemas (data model)

Why these two: together they cover both halves of a real migration. **LMS** is mostly PL/SQL: functions, procedures with business rules and application errors, triggers that keep stock and fines correct, views, and a package. **HR** is Oracle's own sample schema and is mostly DDL and data: named constraints, an index-organized table, a disabled trigger, comments and 2,000 lines of data loaded with `TO_DATE`. One finds where PL/SQL breaks, the other finds where schema definitions break.

### LMS: a Library Management System

```mermaid
erDiagram
    PUBLISHERS ||--o{ BOOKS : publishes
    CATEGORIES ||--o{ BOOKS : groups
    BOOKS ||--o{ BOOK_AUTHORS : "written by"
    AUTHORS ||--o{ BOOK_AUTHORS : writes
    BOOKS ||--o{ LOANS : "lent in"
    MEMBERS ||--o{ LOANS : borrows
    STAFF ||--o{ LOANS : "handles"
    LOANS ||--o| FINES : "may cause"
    BOOKS ||--o{ BOOK_AUDIT : "changes logged in"

    BOOKS {
        NUMBER book_id PK
        VARCHAR2 isbn UK
        VARCHAR2 title
        NUMBER total_copies
        NUMBER available_copies
    }
    MEMBERS {
        NUMBER member_id PK
        VARCHAR2 email UK
        VARCHAR2 member_type "STUDENT, FACULTY, PUBLIC"
        VARCHAR2 status "ACTIVE, SUSPENDED"
    }
    LOANS {
        NUMBER loan_id PK
        DATE loan_date
        DATE due_date
        DATE return_date "NULL while open"
    }
    FINES {
        NUMBER fine_id PK
        NUMBER loan_id FK
        NUMBER amount
        CHAR paid "Y or N"
    }
```

Ten tables, nine sequences, seven indexes, three functions, three procedures, three triggers, four views and one package. The rules live in the database, which is what makes it a useful test of PL/SQL:

```mermaid
flowchart LR
    I["issue_book"] -->|"checks member, stock,<br/>fines, loan limit<br/>ORA-20001 to 20005"| L[("LOANS<br/>new row")]
    L -->|"trg_loans_ai"| S["BOOKS<br/>available_copies - 1"]
    R["return_book"] -->|"sets return_date"| L2[("LOANS<br/>returned")]
    L2 -->|"trg_loans_au_return"| S2["BOOKS<br/>available_copies + 1"]
    L2 -->|"late: fn_calc_fine"| F[("FINES<br/>new row")]
    P["pay_fine"] -->|"marks paid"| F
    U["insert, update title,<br/>delete a book"] -->|"trg_books_audit"| A[("BOOK_AUDIT")]
```

The package `lms_circulation` ([`07_package.sql`](corpus/oracle/lms/07_package.sql)) groups the desk operations on top of these tables: `member_label` (`DECODE`), `open_loan_count`, `top_borrower` (`ROWNUM`), `overdue_list` (a cursor), `renew_loan` (two overloads, a `%ROWTYPE` record, a private helper, a public exception) and a per-session counter of renewals (package state). It was written for Oracle and checked on Oracle Database Free before it was migrated.

### HR: Oracle's Human Resources sample schema

Seven tables (`regions`, `countries`, `locations`, `departments`, `employees`, `jobs`, `job_history`), sequences, indexes, a view, two procedures and two triggers, from Oracle's sample schemas 21.1. `employees` refers to itself (manager) and to `departments`, which refers back to `employees` (department manager). That cycle is why the load order and the foreign keys needed care.

## What had to change

Most of the PL/SQL ran as it was. The changes were mostly in table definitions and a few built-ins:

- **Missing built-ins.** `RAISE_APPLICATION_ERROR` is a small shim. HR data uses plain date values instead of `TO_DATE`.
- **Constraints.** Inline named `NOT NULL`, foreign keys without a column list, and a primary key plus a self-referencing foreign key in one statement were rewritten.
- **No equivalent.** `ORGANIZATION INDEX` was removed. HR's `secure_employees` trigger is installed switched off in Oracle; MariaDB cannot disable a trigger, so it is not created (same behaviour).
- **Silent date arithmetic.** `DATE - DATE` and `DATE + n` do not count days on MariaDB, and raise no error. The migrated code uses `DATEDIFF` / `ADDDATE`. In the package, the original renewal moved a due date by 14 *seconds*.
- **Packages.** Bodies, package state, private routines and `%ROWTYPE` work. A spec can only declare routines, so its public constant became a `DEFAULT` parameter and its public exception was dropped (callers test the error number). The two `renew_loan` overloads became one procedure with a `DEFAULT`, and the package-level cursor moved into its function.

Every changed line in `corpus/mariadb/` has a `-- MIGRATION:` comment next to it. The full diffs are in [`results/diffs/`](results/diffs/).

These have no MariaDB equivalent (each is backed by a probe). The last line is from our package; the others are not used by either schema, but a migration of other code will meet them:

- `BULK COLLECT` and `FORALL`
- `PRAGMA AUTONOMOUS_TRANSACTION`
- `CREATE TYPE … AS OBJECT`
- Statement-level triggers and `ALTER TRIGGER … DISABLE`
- Package specs with constants, variables or exceptions, overloaded package routines, and cursors at package level

The silent wrong answers under `sql_mode=ORACLE` alone are listed in [`docs/SILENT_DIFFERENCES.md`](docs/SILENT_DIFFERENCES.md). That is the case where MariaDB looks like Oracle and is not.

## Moving piece by piece

An Oracle application does not have to move all at once. Routines keep the `sql_mode` they were created with, so Oracle-mode objects can live in their own database next to code in the default mode. The order that worked here:

```mermaid
flowchart LR
    S1["1. Server settings<br/>+ shim file"] --> S2["2. Sequences,<br/>tables, indexes"]
    S2 --> S3["3. Data"]
    S3 --> S4["4. Routines that<br/>run unchanged"]
    S4 --> S5["5. Rewritten routines<br/>and triggers, one by one"]
    S5 --> S6["6. Views"]
    S6 --> S7["7. No equivalent:<br/>redesign or keep on Oracle"]
```

After each step, run the cases for what has moved. The reasons for this order and a list of the pitfalls that cost the most time are in [`docs/MIGRATION_GUIDE.md`](docs/MIGRATION_GUIDE.md#migrating-your-own-schema).

## How to run it

You need Docker, Python 3 and `make`.

```sh
make setup            # Python environment
make mariadb          # MariaDB 11.8 (3307) and 13.0 (3308)
make check            # LMS: 85 cases on both versions
make check-hr         # HR: 57 cases on both versions

make verify-naive     # LMS with only sql_mode=ORACLE (shows the silent wrong answers)
make verify-hr-naive  # same for HR

make up               # also starts Oracle Database Free (1521) and a pre-configured MariaDB (3309)
make oracle-verify    # loads the original code into Oracle and runs the same cases there
make check-env        # the whole environment: Oracle load and check, HR install, all cases on 3309

make charts           # redraw docs/charts/ from results/
```

The passwords in the compose file are for local test containers only; the tools read them from `MDB_PASSWORD` / `ORA_PASSWORD`.

`make probe` re-runs the 132 feature probes. `make baseline` / `make baseline-hr` show how much of the original Oracle code runs before any migration. `make down` stops everything; the Oracle data volume is kept.

## Folder layout

```
config/    MariaDB settings that make it behave more like Oracle
corpus/    the SQL code
  oracle/    the original Oracle code
  mariadb/   the same code after migration
docs/      the findings, and charts/ drawn from results/
tools/     loaders, probes, verification and the chart script
tests/     the test cases, shared by MariaDB and Oracle
results/   saved outputs the docs cite
.github/   the GitHub Actions workflow
```

`corpus/oracle/` is the code as received, with two exceptions. `lms/07_package.sql` (the package) was written by us, for Oracle, and checked there before it was migrated. And 48 comments in `lms/04_data.sql` were moved in front of the semicolon, because SQL*Plus skipped those lines. The same change is in `corpus/mariadb/`, so the migration diff is unaffected ([details](docs/COMPATIBILITY_MATRIX.md#notes)).

## Read more

- [`docs/COMPATIBILITY_MATRIX.md`](docs/COMPATIBILITY_MATRIX.md): every object, what happened to it, and how it was verified on MariaDB and on Oracle; plus a feature matrix for 11.8 and 13.0.
- [`docs/SILENT_DIFFERENCES.md`](docs/SILENT_DIFFERENCES.md): the cases where MariaDB gives a different answer without an error.
- [`docs/MIGRATION_GUIDE.md`](docs/MIGRATION_GUIDE.md): how to migrate your own schema, and how to repeat or extend this work.

## Team

Sara Gaire and Sadriddin Salokhiddinov (Constructor University, team14). Made for area 18, "Oracle compatibility and incremental migration", of the [MariaDB student database projects, 2026-09](https://mariadb.org/bachelor_hackathon_2026-09/).

## License

MIT, see [`LICENSE`](LICENSE). The HR sample schema in `corpus/oracle/hr/` is published by Oracle under the MIT license; its own notice is in that folder.
