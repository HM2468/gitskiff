#!/usr/bin/env bash
# Creates the GitSkiff databases. The postgres image runs it automatically
# only on an empty data directory (first init); it is idempotent, so it can
# also be re-run by hand on an existing one:
#   docker exec postgres18 /docker-entrypoint-initdb.d/init.sh
#
# Database names come from the same values rails and lfsd use (docker/config.yml,
# passed by compose.yml):
#   DB_NAME            Rails production database (rails db:migrate creates the tables)
#   LFS_DB_NAME        git-lfs database (lfsd creates its own tables, AutoMigrate)
#   PRAEFECT_DB_NAME   Praefect (gitaly HA) database, see docs/gitaly_ha.md;
#                      `praefect sql-migrate` creates its tables. Created even
#                      while Praefect is not deployed: an empty database costs
#                      nothing and enabling HA needs no database step.
# Only the empty databases: tables and initial data come from each component's
# own migrations.
set -euo pipefail

: "${DB_NAME:?DB_NAME (Rails database) is not set}"
: "${LFS_DB_NAME:?LFS_DB_NAME (git-lfs database) is not set}"
: "${PRAEFECT_DB_NAME:?PRAEFECT_DB_NAME (Praefect database) is not set}"
PGUSER_NAME="${POSTGRES_USER:-postgres}"

# create_db <name>: creates the database, owned by POSTGRES_USER (default
# postgres, as in the image), unless it exists. The name is passed as a psql
# variable and quoted by format(%I).
create_db() {
  echo "[init] database $1..."
  psql -v ON_ERROR_STOP=1 --username "$PGUSER_NAME" --dbname postgres \
    -v name="$1" <<-'EOSQL'
	SELECT format('CREATE DATABASE %I', :'name')
	WHERE NOT EXISTS (SELECT FROM pg_database WHERE datname = :'name')\gexec
	EOSQL
}

create_db "$DB_NAME"
create_db "$LFS_DB_NAME"
create_db "$PRAEFECT_DB_NAME"
