#!/usr/bin/env bash
# Executed automatically by the postgres image only when the data directory is empty (first init)
set -e

echo "[init] creating database gitskiff_local..."
psql -v ON_ERROR_STOP=1 --username "$POSTGRES_USER" <<-EOSQL
  SELECT 'CREATE DATABASE gitskiff_local'
  WHERE NOT EXISTS (SELECT FROM pg_database WHERE datname = 'gitskiff_local')\gexec
EOSQL

# lfsd creates its own tables (AutoMigrate) but needs the database to exist
echo "[init] creating database gitskiff_lfs..."
psql -v ON_ERROR_STOP=1 --username "$POSTGRES_USER" <<-EOSQL
  SELECT 'CREATE DATABASE gitskiff_lfs'
  WHERE NOT EXISTS (SELECT FROM pg_database WHERE datname = 'gitskiff_lfs')\gexec
EOSQL

if [ -f /docker-entrypoint-initdb.d/sample.sql ]; then
  echo "[init] importing sample.sql into gitskiff_local..."
  psql -v ON_ERROR_STOP=1 --username "$POSTGRES_USER" --dbname gitskiff_local \
    < /docker-entrypoint-initdb.d/sample.sql
  echo "[init] import done."
else
  echo "[init] no sql dump found, skipping import."
fi
