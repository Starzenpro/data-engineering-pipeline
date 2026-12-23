#!/usr/bin/env bash
# Keep the entire demo on a private Unix socket. Never use an existing database.
set -euo pipefail
cd "$(dirname "$0")"
for cmd in initdb pg_ctl psql python; do
  command -v "$cmd" >/dev/null || { echo "Missing $cmd. Add PostgreSQL 16 bin to PATH."; exit 1; }
done
if [[ $(id -u) == 0 ]]; then echo "Run as a non-root user."; exit 1; fi
root=$(mktemp -d)
cleanup() {
  if [[ -f "$root/db/postmaster.pid" ]]; then
    pg_ctl -D "$root/db" -m fast -w stop || return
  fi
  rm -rf -- "$root"
}
trap cleanup EXIT
unset PGSERVICE PGSERVICEFILE PGHOSTADDR PGOPTIONS
export PGHOST="$root" PGUSER=demo PGDATABASE=postgres PGPORT=5432
initdb -U demo -D "$root/db" -A trust --no-locale -E UTF8 >/dev/null
pg_ctl -D "$root/db" -l "$root/server.log" -o "-k $root -c listen_addresses=''" -w start
for run in 1 2; do
  bash scripts/load-subscriptions.sh
  test "$(psql -XAtc 'SELECT * FROM service_metrics')" = '2|255.00|3'
done
python -m uvicorn reporting:app --host 127.0.0.1 --port 8090
