A project for area 18, "Oracle compatibility and incremental migration" for the [MariaDB student database projects, 2026-09](https://mariadb.org/bachelor_hackathon_2026-09/).

# Can Oracle PL/SQL run on MariaDB?

MariaDB's `sql_mode=ORACLE` accepts a large subset of PL/SQL. This repository takes two real Oracle schemas, runs them on MariaDB, and records exactly what worked untouched, what needed a change, and what has no equivalent.

**The finding that matters most:** with only `sql_mode=ORACLE` switched on, **7 of 62 LMS cases and 6 of 57 HR cases return a wrong answer with no error**. An empty string is not treated as NULL, `'student'` and `'STUDENT'` compare equal, and a number that is too large is silently cut down. Extra server settings in [`config/mariadb-oracle.cnf`](config/mariadb-oracle.cnf) fix those; date arithmetic that counts seconds instead of days can only be fixed in the code.

```sh
make setup && make mariadb && make check && make check-hr
```

That loads the migrated schemas into MariaDB 11.8 and 13.0 and runs every verification case. Expect `62/62` and `57/57`. The same behavioral cases also pass on Oracle Database Free (`make oracle-verify`): `59/59` LMS after skipping 3 MariaDB-only cases, and `57/57` HR. Evidence is in [`results/oracle/`](results/oracle/).

| | LMS | HR |
|---|---|---|
| Schema objects | 39 | 32 |
| Run on MariaDB without any change | 29 | 16 |
| Needed a change | 10 | 15 |
| No MariaDB equivalent | 0 | 1 |
| Cases passing (MariaDB 11.8 and 13.0) | 62 / 62 | 57 / 57 |
| Cases passing on Oracle Database Free | 59 / 59 (3 MariaDB-only skipped) | 57 / 57 |
| Wrong answer with only `sql_mode=ORACLE` | 7 | 6 |

The two schemas: **LMS**, a Library Management System with tables, triggers, procedures, functions and views; and **HR**, Oracle's own Human Resources sample schema. Both keep the Oracle originals in `corpus/oracle/` untouched and the migrated copies in `corpus/mariadb/`, so `results/diffs/` is an honest record of every change.

## Method

1. Load the unchanged Oracle files under plain `sql_mode=ORACLE` (`make baseline`) and record what fails.
2. Isolate each failure with a one-feature probe (`make probe`, 125 probes).
3. Make the smallest change that works, with a `-- MIGRATION:` comment naming what and why; shared built-ins go in `00_compat.sql` / `hr_compat.sql`.
4. Verify on MariaDB 11.8 and 13.0 with object-level cases (`make check`, `make check-hr`), including the naive settings that expose silent wrong answers.
5. Run the same behavioral cases on Oracle Database Free (`make oracle-verify`) so "matches Oracle" means a second engine, not only the documentation.

## Where Oracle mode loses

These have no MariaDB equivalent. Neither corpus uses them, but a migration of other code will hit them:

- `BULK COLLECT` and `FORALL`
- `PRAGMA AUTONOMOUS_TRANSACTION`
- `CREATE TYPE … AS OBJECT`
- Statement-level triggers and `ALTER TRIGGER … DISABLE`

The silent wrong answers under `sql_mode=ORACLE` alone are listed in [`docs/SILENT_DIFFERENCES.md`](docs/SILENT_DIFFERENCES.md). That is the case where MariaDB looks like Oracle and is not.

## What had to change

Most of the PL/SQL ran as it was. The changes were mostly in table definitions and a few built-ins:

- **Missing built-ins.** `RAISE_APPLICATION_ERROR` is a small shim. HR data uses plain date values instead of `TO_DATE`.
- **Constraints.** Inline named `NOT NULL`, foreign keys without a column list, and a primary key plus a self-referencing foreign key in one statement were rewritten.
- **No equivalent.** `ORGANIZATION INDEX` was removed. HR's `secure_employees` trigger is installed switched off in Oracle; MariaDB cannot disable a trigger, so it is not created (same behaviour).
- **Silent date arithmetic.** `DATE - DATE` and `DATE + n` count seconds on MariaDB, not days. The migrated code uses `DATEDIFF` / `ADDDATE`.

Every changed line in `corpus/mariadb/` has a `-- MIGRATION:` comment next to it. The full diffs are in `results/diffs/`.

## How to run it

You need Docker, Python 3 and `make`.

```sh
make setup            # Python environment
make mariadb          # MariaDB 11.8 (3307) and 13.0 (3308)
make check            # LMS: 62 cases on both versions
make check-hr         # HR: 57 cases on both versions

make verify-naive     # LMS with only sql_mode=ORACLE (shows the silent wrong answers)
make verify-hr-naive  # same for HR

make up               # also starts Oracle Database Free (1521) and a pre-configured MariaDB (3309)
make oracle-verify    # same behavioral cases against real Oracle; skips MariaDB-only cases
```

`make probe` re-runs the 125 feature probes. `make baseline` / `make baseline-hr` show how much of the original Oracle code runs before any migration.

## Folder layout

```
config/    MariaDB settings that make it behave more like Oracle
corpus/    the SQL code
  oracle/    the original Oracle code, unchanged
  mariadb/   the same code after migration
docs/      the findings
tools/     loaders, probes and verification
tests/     the test cases
results/   saved outputs the docs cite
```

## Read more

- [`docs/COMPATIBILITY_MATRIX.md`](docs/COMPATIBILITY_MATRIX.md) — every object, what happened to it, and how it was verified on MariaDB and on Oracle.
- [`docs/SILENT_DIFFERENCES.md`](docs/SILENT_DIFFERENCES.md) — the cases where MariaDB gives a different answer without an error.
- [`docs/MIGRATION_GUIDE.md`](docs/MIGRATION_GUIDE.md) — how the work was done, and how to migrate another schema the same way.

## Team

Sara Gaire and Sadriddin Salokhiddinov (Constructor University, team14).

## License

MIT, see [`LICENSE`](LICENSE). The HR sample schema in `corpus/oracle/hr/` is published by Oracle under the MIT license; its own notice is in that folder.
