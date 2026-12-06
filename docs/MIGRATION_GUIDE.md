# Migration guide: Oracle → MariaDB under `sql_mode=ORACLE`

What happened to each object of `corpus/oracle/lms` and `corpus/oracle/hr` when it ran on MariaDB under `sql_mode=ORACLE`, with the evidence.

| File | What it is |
|---|---|
| [`COMPATIBILITY_MATRIX.md`](COMPATIBILITY_MATRIX.md) | **The deliverable.** One row per object (unchanged / rewritten / no equivalent), the change, why, and how it was verified. Also a feature matrix for 11.8 vs 13.0. |
| [`SILENT_DIFFERENCES.md`](SILENT_DIFFERENCES.md) | Differences that return wrong results without an error: NULL vs `''`, date arithmetic, autocommit, collation, strict mode, NUMBER→DOUBLE, error codes. Source material for the migration guide. |
| [`config/mariadb-oracle.cnf`](../config/mariadb-oracle.cnf) | Server settings that remove those differences. Mount into the MariaDB container. |
| [`results/diffs/lms.diff`](../results/diffs/lms.diff), [`results/diffs/hr.diff`](../results/diffs/hr.diff) | `diff -ru corpus/oracle/<name> corpus/mariadb/<name>`: the full migration effort per corpus. |
| `tools/run_objects.py` | Loads `.sql` files statement by statement (SQL*Plus `/` rules) in one session and reports each object's result. |
| `tools/probe_features.py` | 132 isolated probes, one per Oracle feature, with the Oracle-documented result next to MariaDB's. |
| `tools/verify_objects.py` + `tests/cases_lms.json`, `tests/cases_hr.json` | 85 LMS + 57 HR object-level cases (inputs, NULLs, `''`, boundaries, every error path). Each case runs on a fresh load. Cases are data, so the harness can reuse them. A cases file names its corpus and load order (`"corpus"`, `"load"`); without them it means LMS. |
| `results/probes/`, `results/verify/results_*.json` | Saved outputs of the runs the matrix cites. |

## Migrating your own schema

The short version, for someone with their own Oracle code and a MariaDB server.

1. **Set the server up first.** Use [`config/mariadb-oracle.cnf`](../config/mariadb-oracle.cnf): `sql_mode=ORACLE,STRICT_TRANS_TABLES,ERROR_FOR_DIVISION_BY_ZERO,EMPTY_STRING_IS_NULL`, `autocommit=0`, collation `utf8mb4_nopad_bin`. Without it, 13 of our 142 cases give a wrong answer and none of them raises an error ([SILENT_DIFFERENCES.md](SILENT_DIFFERENCES.md)).
2. **Load the unchanged code once** with `tools/run_objects.py` and keep the result. It tells you which statements fail. Most failures are knock-on errors: fix the first failing table and many others disappear.
3. **Find the real cause of each failure** in the feature matrix of [COMPATIBILITY_MATRIX.md](COMPATIBILITY_MATRIX.md#feature-matrix-reusable-for-other-code-bases). If the feature is not there, write a probe for it (below).
4. **Make the smallest change that works** and mark it with `-- MIGRATION: <what> (<why>)`. Put shims for missing built-ins in one file (`00_compat.sql`) instead of editing every call.
5. **Prove it by running it**: write cases for each object (normal input, NULL, `''`, a boundary, each error) and run them on MariaDB and on Oracle (`make oracle-verify`). Reading the code is not enough: the dangerous differences compile and run.

### Moving in pieces (incremental migration)

You do not have to move everything at once. Routines keep the `sql_mode` they were created with, so Oracle-mode objects can sit in their own database on a server where other code runs in the default mode. An order that worked here:

| Step | What moves | Why in this order |
|---|---|---|
| 1 | Server settings and the shim file | Everything after depends on them |
| 2 | Sequences, tables, indexes | Most of the changes are here (constraints, `ORGANIZATION INDEX`, function-based indexes). A failing table blocks everything that uses it |
| 3 | Data | On 11.8 use `DATE 'yyyy-mm-dd'` literals; `TO_DATE` is missing there and is a keyword on 13.0 |
| 4 | Functions and procedures that run unchanged | No risk, and the next steps call them |
| 5 | Rewritten functions, procedures and triggers, one at a time | Each one gets its cases before the next one moves |
| 6 | Views | They read from everything above |
| 7 | Objects with no equivalent | Redesign them in the application, or leave them on Oracle |

After each step, run the cases for what has moved so far. In this project 29 of the 40 LMS objects and 16 of the 32 HR objects moved without any change.

### The pitfalls that cost the most time

| Oracle code | What MariaDB does | Fix |
|---|---|---|
| `''` is NULL | `''` is a value | `EMPTY_STRING_IS_NULL` |
| `'abc' <> 'ABC'`, `'abc' <> 'abc '` | equal under the default collation | `utf8mb4_nopad_bin` |
| `date1 - date2`, `date + n` count days | they do not count days, and raise no error | `DATEDIFF`, `ADDDATE` |
| `NUMBER` without precision | becomes `DOUBLE` (binary floating point) | declare `NUMBER(p,s)` for money and other exact values |
| `TO_CHAR(d, 'DY')` gives `SAT` | gives `Sat` | `UPPER(TO_CHAR(...))` |
| `CREATE INDEX ... (UPPER(col))` | rejected | index an `INVISIBLE` virtual column |
| `CONSTRAINT c NOT NULL` inline | rejected | plain `NOT NULL` |
| `WITH READ ONLY` view | rejected; dropping it leaves the view updatable | `ALGORITHM=TEMPTABLE` |
| Trigger installed `DISABLED` | no disabled state | do not create it |
| `RAISE_APPLICATION_ERROR` | missing | a small procedure, same error numbers |
| Constant, variable or exception in a package spec | rejected | `DEFAULT` parameters, body variables, error numbers |
| Overloaded package routines | "already exists" | one routine with `DEFAULT` parameters |
| Cursor at package-body level | rejected | declare it in the routine that uses it |

## Reproduce

```sh
# MariaDB 11.8 (pinned target) and 13.0 (latest, for the version watch)
docker compose up -d --wait mariadb mariadb-13   # same as: make mariadb
python3 -m venv .venv && .venv/bin/pip install -r requirements.txt   # same as: make setup

# 1. Baseline: the UNCHANGED Oracle files, plain sql_mode=ORACLE
.venv/bin/python tools/run_objects.py --reset --sql-mode ORACLE --autocommit 1 --collation default --quiet \
  corpus/oracle/lms/02_schema.sql corpus/oracle/lms/03_plsql.sql corpus/oracle/lms/04_data.sql corpus/oracle/lms/05_views.sql corpus/oracle/lms/06_queries.sql

# 2. Feature probes (uses docker exec; MDB_CONTAINER picks the server)
python3 tools/probe_features.py --md results/probes/features_oracle_mode.md
python3 tools/probe_features.py --extra-mode EMPTY_STRING_IS_NULL --md results/probes/features_oracle_esin.md
MDB_CONTAINER=lms-mariadb-13 python3 tools/probe_features.py --md results/probes/features_oracle_mode_13.0.md

# 3. Load the migrated corpus (recommended settings are the defaults)
.venv/bin/python tools/run_objects.py --reset corpus/mariadb/lms/0*.sql

# 4. Verify: 85/85 expected; naive settings give 78/85; 13.0 gives 85/85
.venv/bin/python tools/verify_objects.py
.venv/bin/python tools/verify_objects.py --sql-mode ORACLE --collation default --autocommit 1
MDB_PORT=3308 .venv/bin/python tools/verify_objects.py
```

Connection settings come from the environment: `MDB_HOST`, `MDB_PORT` (3307), `MDB_USER`, `MDB_PASSWORD`, `MDB_DATABASE`.

The same steps are available as `make baseline`, `make probe`, `make load`, `make verify`, `make verify-naive` and `make verify-latest`. Run `make check` before each commit.

For HR (database `hr`): `make baseline-hr`, `make load-hr`, `make verify-hr` (57/57), `make verify-hr-naive` (51/57), `make verify-hr-latest`, and `make check-hr` before each commit.

## Continuing the work

Every rule below keeps `diff -ru corpus/oracle/<name> corpus/mariadb/<name>` an honest record of the migration.

**Migrating a new corpus or file** (done: `lms`, `hr`):
1. Put the Oracle code in `corpus/oracle/<name>/` unchanged, and check that it loads in Oracle (`make oracle-load`). Copy it to `corpus/mariadb/<name>/` with the same file names.
2. Run it through `run_objects.py` with the baseline settings (as `make baseline` does for `lms`) to see what fails as-is. For each failure, find or add a probe that isolates the feature (below) before changing code.
3. Make the smallest change that works, with a `-- MIGRATION: <what> (<why>)` comment above it. If the same Oracle built-in is used in several places, add a shim to `00_compat.sql` instead of editing each call.
4. Add cases for the object to `tests/cases_lms.json` (or a new `tests/cases_<name>.json` with `"corpus"` and `"load"` keys): happy path, NULL, `''`, a boundary, and every error it can raise.
5. Add or update the object's row in `COMPATIBILITY_MATRIX.md`, and update the headline counts.

**Adding a probe:** append a tuple to `PROBES` in `tools/probe_features.py`: `(id, feature, used_in, script, oracle_expected)`. The script uses `$$` between statements. Probes added for HR are at the end of the list. IDs: `T` types/DDL, `F` functions, `P` PL/SQL, `R` triggers, `D` dictionary, `N` NULL/numeric semantics, `X` features not in the corpus.

**Adding a case:** add an object to `cases` in `tests/cases_lms.json`. No code changes are needed; the format is described in its `_doc` field.

**Changing the pinned version:** set `MDB_VER`/`LATEST` in the Makefile, then run `make probe verify verify-latest` and update the 11.8/13.0 columns of the feature matrix. A gap that closes in a new release is a result worth recording.

## Commit convention

One logical part per commit, prefixed by area, so the history can be pushed and reviewed piece by piece:
`corpus:` (Oracle source), `migrate:` (corpus/mariadb/), `probe:`, `verify:`, `tools:`, `docs:`. Commit generated outputs (`results/probes/`, `results/verify/results_*.json`, `results/diffs/*.diff`) together with the change that produced them.

## Environment

[`docker-compose.yml`](../docker-compose.yml) starts everything the project uses:

| Service | Port | Role |
|---|---|---|
| `mariadb` | 3307 | MariaDB 11.8, stock settings (the pinned target) |
| `mariadb-13` | 3308 | MariaDB 13.0, stock settings (version watch) |
| `mariadb-configured` | 3309 | MariaDB 11.8 with [`config/mariadb-oracle.cnf`](../config/mariadb-oracle.cnf) mounted |
| `oracle` | 1521 | Oracle Database Free 23ai, for the original `corpus/oracle/` code |

`make mariadb` starts the two test servers. `make up` starts all four. HR's Oracle `hr_install.sql` / `hr_uninstall.sql` (user + tablespace + `ACCEPT` prompts) stay Oracle-only; on MariaDB the equivalent is `CREATE DATABASE hr` plus a granted user (`make install-hr`).

## Oracle side-by-side

`tests/cases_lms.json` and `tests/cases_hr.json` hold inputs and expected results per object. Run them on MariaDB with `make check` / `make check-hr`, and on Oracle with `make oracle-verify` (needs `make up` first). MariaDB-only cases (EXPLAIN plans, the invisible `title_upper` column, `changed_by = root`) are skipped on Oracle and named in the JSON. See "Notes" in the matrix for number normalisation and error-code mapping. `SILENT_DIFFERENCES.md` §1 is the NULL section of this guide.
