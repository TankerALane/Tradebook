#!/bin/sh
# Runs once, when the database volume is empty (postgres image: /docker-entrypoint-initdb.d).
# Two roles: tb_writer (the fetcher: owns the tables) and tb_reader (the API: SELECT only).
# Passwords come from the container's environment; nothing secret is in this file.
set -eu
: "${TB_WRITER_PASSWORD:?set TB_WRITER_PASSWORD}"
: "${TB_READER_PASSWORD:?set TB_READER_PASSWORD}"
psql -v ON_ERROR_STOP=1 --username "$POSTGRES_USER" --dbname "$POSTGRES_DB" -v dbname="$POSTGRES_DB" \
    -v writer_pw="$TB_WRITER_PASSWORD" -v reader_pw="$TB_READER_PASSWORD" <<'SQL'
CREATE ROLE tb_writer LOGIN PASSWORD :'writer_pw';
CREATE ROLE tb_reader LOGIN PASSWORD :'reader_pw';
REVOKE ALL ON DATABASE :"dbname" FROM PUBLIC;
GRANT CONNECT ON DATABASE :"dbname" TO tb_writer, tb_reader;
ALTER SCHEMA public OWNER TO tb_writer;
GRANT USAGE ON SCHEMA public TO tb_reader;
-- Every table the fetcher creates (partitions too) is readable by the API, and nothing more.
ALTER DEFAULT PRIVILEGES FOR ROLE tb_writer IN SCHEMA public GRANT SELECT ON TABLES TO tb_reader;
SQL
