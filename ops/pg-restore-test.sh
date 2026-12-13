#!/usr/bin/env bash
# Restore drill: restores a dump into a throwaway Postgres container with no
# network, then compares row counts per table with the live database.
#
#   pg-restore-test.sh /path/to/aicompliance-....dump
#
# Rows written to the live database after the dump was taken show up as
# differences, so test a dump taken just before (pg-backup.sh predeploy writes
# one on demand). Exits non-zero if the restore fails or any count differs.

set -euo pipefail

dump="${1:-}"
if [ ! -f "$dump" ]; then
  echo "usage: $0 /path/to/dump" >&2
  exit 2
fi

live="${PG_CONTAINER:-aicompliance_postgres}"
database="${PG_DATABASE:-aicompliance}"
image="${PG_IMAGE:-pgvector/pgvector:pg16}"
scratch="aicompliance-restore-test-$$"
work="$(mktemp -d)"

cleanup() {
  docker rm -f "$scratch" > /dev/null 2>&1 || true
  rm -rf "$work"
}
trap cleanup EXIT

echo "Starting throwaway Postgres ($image) as $scratch"
# --network none: nothing can reach it and it can reach nothing, so trust
# auth is safe for the few minutes it lives.
docker run -d --name "$scratch" --network none \
  -e POSTGRES_HOST_AUTH_METHOD=trust "$image" > /dev/null

# The image starts a temporary server for initdb, then restarts; wait for the
# real one, which listens on TCP.
for _ in $(seq 1 60); do
  if docker exec "$scratch" pg_isready -h 127.0.0.1 -U postgres > /dev/null 2>&1; then
    break
  fi
  sleep 1
done
docker exec "$scratch" pg_isready -h 127.0.0.1 -U postgres > /dev/null

echo "Restoring $dump"
docker exec -i "$scratch" pg_restore -U postgres -d postgres --create \
  --exit-on-error < "$dump"

# Prints "schema.table|rows" for every table.
row_counts() {
  docker exec -i "$1" psql -U postgres -d "$database" -At -v ON_ERROR_STOP=1 <<'SQL'
SELECT format('SELECT %L || ''|'' || count(*) FROM %I.%I',
              table_schema || '.' || table_name, table_schema, table_name)
FROM information_schema.tables
WHERE table_type = 'BASE TABLE'
  AND table_schema NOT IN ('pg_catalog', 'information_schema')
\gexec
SQL
}

# join and cmp need both lists in the same byte order, whatever the database's
# collation sorted them by.
export LC_ALL=C
row_counts "$scratch" | sort > "$work/restored"
row_counts "$live" | sort > "$work/live"

printf '%-40s %10s %10s\n' TABLE RESTORED LIVE
join -t '|' -a 1 -a 2 -e '-' -o '0,1.2,2.2' "$work/restored" "$work/live" \
  | while IFS='|' read -r table restored current; do
      mark=""
      [ "$restored" = "$current" ] || mark="  <- differs"
      printf '%-40s %10s %10s%s\n' "$table" "$restored" "$current" "$mark"
    done

if cmp -s "$work/restored" "$work/live"; then
  echo "OK: every table has the same row count as the live database."
else
  echo "MISMATCH: see the tables marked above." >&2
  exit 1
fi
