#!/bin/sh
# Runs once, when the database volume is empty (Postgres image: docker-entrypoint-initdb.d).
# Creates the unprivileged role the backend connects as, and makes it the owner of the
# database, so migrations work without superuser rights.
set -e
psql -v ON_ERROR_STOP=1 -v app="$APP_DB_USER" -v pw="$APP_DB_PASSWORD" -v db="$POSTGRES_DB" \
     --username "$POSTGRES_USER" --dbname "$POSTGRES_DB" <<'EOSQL'
CREATE ROLE :"app" LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE PASSWORD :'pw';
ALTER DATABASE :"db" OWNER TO :"app";
GRANT ALL ON SCHEMA public TO :"app";
EOSQL
