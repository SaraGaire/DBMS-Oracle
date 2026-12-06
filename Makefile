# One command per task, grouped by project part.
PY      := .venv/bin/python
MDB_VER := 11.8
LATEST  := 13.0

.PHONY: setup up mariadb oracle down status env-check oracle-load oracle-load-lms oracle-load-hr \
        oracle-check oracle-verify install-hr uninstall-hr verify-configured check-env \
        load baseline probe verify verify-naive verify-latest diff check \
        load-hr baseline-hr verify-hr verify-hr-naive verify-hr-latest check-hr charts

setup:
	python3 -m venv .venv
	.venv/bin/pip install -q -r requirements.txt

# ---------- Environment: the databases, Oracle load, HR install ----------
# docker-compose.yml starts every database. Ports: Oracle 1521, MariaDB 11.8 3307,
# MariaDB 13.0 3308, MariaDB 11.8 with config/mariadb-oracle.cnf 3309.
ORA_LMS := sqlplus -S -L lms/lms@//localhost/FREEPDB1
ORA_SYS := sqlplus -S -L system/oracle@//localhost/FREEPDB1
CONFIGURED := MDB_PORT=3309

up:                       ## start Oracle and the three MariaDB servers, wait until all are ready
	docker compose up -d --wait

mariadb:                  ## only the two MariaDB test servers (enough for check and check-hr)
	docker compose up -d --wait mariadb mariadb-13

oracle:                   ## only Oracle
	docker compose up -d --wait oracle

down:                     ## stop and remove the containers (the loaded Oracle data is kept)
	docker compose down

status:
	docker compose ps

env-check:                ## the configured server really runs with the Oracle-like settings
	docker exec lms-mariadb-configured mariadb -uroot -proot -e \
	  "SELECT @@GLOBAL.sql_mode, @@GLOBAL.autocommit, @@GLOBAL.collation_server"

# The ORIGINAL code from corpus/oracle/ goes into real Oracle, unchanged.
oracle-load: oracle-load-lms oracle-load-hr

oracle-load-lms:          ## LMS: run_all.sql as user lms (it drops old objects first, so it can be rerun)
	echo exit | docker exec -i -w /corpus/lms lms-oracle $(ORA_LMS) @run_all.sql > results/oracle/lms_load.log
	@echo "LMS loaded into Oracle (log: results/oracle/lms_load.log)"

# Non-interactive bootstrap (drops/recreates HR user), then install schema as HR.
oracle-load-hr:           ## HR: create user and install schema
	docker exec -i lms-oracle $(ORA_SYS) @/tools/hr_bootstrap.sql > results/oracle/hr_load.log
	echo exit | docker exec -i -w /corpus/hr lms-oracle sqlplus -S -L hr/hr@//localhost/FREEPDB1 @hr_create.sql >> results/oracle/hr_load.log
	echo exit | docker exec -i -w /corpus/hr lms-oracle sqlplus -S -L hr/hr@//localhost/FREEPDB1 @hr_populate.sql >> results/oracle/hr_load.log
	echo exit | docker exec -i -w /corpus/hr lms-oracle sqlplus -S -L hr/hr@//localhost/FREEPDB1 @hr_code.sql >> results/oracle/hr_load.log
	@echo "HR loaded into Oracle (log: results/oracle/hr_load.log)"

oracle-check:             ## every object compiled, nothing invalid, row counts (saved in results/oracle/)
	docker exec -i lms-oracle $(ORA_LMS) @/tools/check.sql > results/oracle/lms_check.txt; s=$$?; cat results/oracle/lms_check.txt; exit $$s
	docker exec -i lms-oracle sqlplus -S -L hr/hr@//localhost/FREEPDB1 @/tools/check.sql > results/oracle/hr_check.txt; s=$$?; cat results/oracle/hr_check.txt; exit $$s

oracle-verify: oracle-load ## behavioral cases against real Oracle (skips MariaDB-only cases)
	$(PY) tools/verify_oracle.py --cases tests/cases_lms.json --json results/oracle/cases_lms.json
	ORA_USER=hr ORA_PASSWORD=hr $(PY) tools/verify_oracle.py --cases tests/cases_hr.json --json results/oracle/cases_hr.json

# HR install for MariaDB, on the configured server: corpus/mariadb/hr/hr_install.sql
# creates the database and user hr (as root), then the schema is loaded AS hr.
install-hr:
	$(CONFIGURED) MDB_DATABASE=mysql $(PY) tools/run_objects.py --quiet corpus/mariadb/hr/hr_install.sql
	$(CONFIGURED) MDB_USER=hr MDB_PASSWORD=hr MDB_DATABASE=hr $(PY) tools/run_objects.py --reset --quiet $(HR_LOAD)
	docker exec -i lms-mariadb-configured mariadb -uhr -phr hr < tools/mariadb/hr_install_check.sql

uninstall-hr:
	$(CONFIGURED) MDB_DATABASE=mysql $(PY) tools/run_objects.py --quiet corpus/mariadb/hr/hr_uninstall.sql

verify-configured:        ## all test cases on the configured server
	$(CONFIGURED) $(PY) tools/verify_objects.py
	$(CONFIGURED) $(PY) tools/verify_objects.py --cases $(HR_CASES)

check-env: up env-check oracle-load oracle-check install-hr verify-configured   ## the whole environment test

# ---------- Migration and compatibility matrix ----------
load:                     ## migrated corpus into MariaDB 11.8, recommended settings
	$(PY) tools/run_objects.py --reset --quiet --json results/probes/migrated_$(MDB_VER).json corpus/mariadb/lms/0*.sql

baseline:                 ## UNCHANGED Oracle files under plain sql_mode=ORACLE (expected to fail)
	-$(PY) tools/run_objects.py --reset --sql-mode ORACLE --autocommit 1 --collation default --quiet \
	  --json results/probes/baseline_unchanged.json $(filter-out corpus/oracle/lms/01_drop.sql,$(wildcard corpus/oracle/lms/0*.sql))

probe:                    ## one probe per Oracle feature, on 11.8 (two modes) and latest
	python3 tools/probe_features.py --md results/probes/features_oracle_mode.md
	python3 tools/probe_features.py --extra-mode EMPTY_STRING_IS_NULL --md results/probes/features_oracle_esin.md
	MDB_CONTAINER=lms-mariadb-13 python3 tools/probe_features.py --md results/probes/features_oracle_mode_$(LATEST).md

verify:                   ## object-level cases, recommended settings (expect all pass)
	$(PY) tools/verify_objects.py --json results/verify/results_recommended_$(MDB_VER).json

verify-naive:             ## same cases with only sql_mode=ORACLE (shows the silent differences)
	-$(PY) tools/verify_objects.py --sql-mode ORACLE --collation default --autocommit 1 --json results/verify/results_naive_$(MDB_VER).json

verify-latest:
	MDB_PORT=3308 $(PY) tools/verify_objects.py --json results/verify/results_recommended_$(LATEST).json

# The file timestamps diff prints are dropped, so the diffs only change when the SQL does.
NO_TIMES := perl -pe 's/^((?:---|\+\+\+) \S+)\t.*/$$1/'

diff:                     ## regenerate the migration diffs
	diff -ru corpus/oracle/lms corpus/mariadb/lms | $(NO_TIMES) > results/diffs/lms.diff
	diff -ru -x .gitkeep -x README.md -x README.txt \
	  corpus/oracle/hr corpus/mariadb/hr | $(NO_TIMES) > results/diffs/hr.diff

check: load verify verify-latest diff   ## run before every commit to the migration part

# HR sample schema (corpus/oracle/hr -> corpus/mariadb/hr), database 'hr' / 'hr_verify'
HR_ORACLE := $(addprefix corpus/oracle/hr/,hr_create.sql hr_populate.sql hr_code.sql)
HR_LOAD   := $(addprefix corpus/mariadb/hr/,hr_create.sql hr_populate.sql hr_compat.sql hr_code.sql)
HR_CASES  := tests/cases_hr.json

load-hr:                  ## migrated HR schema into MariaDB 11.8, recommended settings
	MDB_DATABASE=hr $(PY) tools/run_objects.py --reset --quiet --json results/probes/migrated_hr_$(MDB_VER).json $(HR_LOAD)

baseline-hr:              ## UNCHANGED Oracle HR files under plain sql_mode=ORACLE (expected to fail)
	-MDB_DATABASE=hr $(PY) tools/run_objects.py --reset --sql-mode ORACLE --autocommit 1 --collation default --quiet \
	  --json results/probes/baseline_hr_unchanged.json $(HR_ORACLE)

verify-hr:
	$(PY) tools/verify_objects.py --cases $(HR_CASES) --json results/verify/results_hr_recommended_$(MDB_VER).json

verify-hr-naive:
	-$(PY) tools/verify_objects.py --cases $(HR_CASES) --sql-mode ORACLE --collation default --autocommit 1 --json results/verify/results_hr_naive_$(MDB_VER).json

verify-hr-latest:
	MDB_PORT=3308 $(PY) tools/verify_objects.py --cases $(HR_CASES) --json results/verify/results_hr_recommended_$(LATEST).json

check-hr: load-hr verify-hr verify-hr-latest diff

# ---------- Charts ----------
charts:                   ## redraw docs/charts/*.svg from the saved results
	python3 tools/make_charts.py
