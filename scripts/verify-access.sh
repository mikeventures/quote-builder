#!/bin/sh
# Rebuild a throwaway database and run the access-rule checks.
# Requires a local PostgreSQL server. Not used on the live website.
set -eu
cd "$(dirname "$0")/.."
DB="${QB_TEST_DB:-quotebuilder_rls_test}"

sudo -u postgres dropdb --if-exists "$DB"
sudo -u postgres createdb "$DB"
sudo -u postgres psql -d "$DB" -v ON_ERROR_STOP=1 -f scripts/pg-test-preamble.sql
sudo -u postgres psql -d "$DB" -v ON_ERROR_STOP=1 -f supabase/schema.sql
sudo -u postgres psql -d "$DB" -v ON_ERROR_STOP=1 -f supabase/block-signup.sql
sudo -u postgres psql -d "$DB" -v ON_ERROR_STOP=1 -f scripts/verify-access.sql
