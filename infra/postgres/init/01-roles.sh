#!/bin/sh
# Creates the two application roles (SPEC §3) and the main + test databases.
#   pipecast_owner — owns the schema, runs Alembic migrations.
#   pipecast_app   — used by API and workers; NOT superuser, NOT BYPASSRLS, so RLS applies.
set -eu

psql -v ON_ERROR_STOP=1 --username "$POSTGRES_USER" --dbname postgres <<-SQL
  CREATE ROLE pipecast_owner LOGIN PASSWORD '${PIPECAST_OWNER_PASSWORD:-pipecast_owner}' NOSUPERUSER NOBYPASSRLS;
  CREATE ROLE pipecast_app LOGIN PASSWORD '${PIPECAST_APP_PASSWORD:-pipecast_app}' NOSUPERUSER NOBYPASSRLS NOCREATEDB NOCREATEROLE;
SQL

for db in pipecast pipecast_test; do
  psql -v ON_ERROR_STOP=1 --username "$POSTGRES_USER" --dbname postgres -c "CREATE DATABASE $db OWNER pipecast_owner;"
  psql -v ON_ERROR_STOP=1 --username "$POSTGRES_USER" --dbname "$db" <<-SQL
    REVOKE ALL ON SCHEMA public FROM PUBLIC;
    ALTER SCHEMA public OWNER TO pipecast_owner;
    GRANT USAGE ON SCHEMA public TO pipecast_app;
    ALTER DEFAULT PRIVILEGES FOR ROLE pipecast_owner IN SCHEMA public
      GRANT SELECT, INSERT, UPDATE, DELETE ON TABLES TO pipecast_app;
    ALTER DEFAULT PRIVILEGES FOR ROLE pipecast_owner IN SCHEMA public
      GRANT USAGE, SELECT ON SEQUENCES TO pipecast_app;
    ALTER DEFAULT PRIVILEGES FOR ROLE pipecast_owner IN SCHEMA public
      GRANT EXECUTE ON FUNCTIONS TO pipecast_app;
SQL
done
