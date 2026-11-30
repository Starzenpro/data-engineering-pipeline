#!/usr/bin/env bash
set -euo pipefail
repository=$(cd "$(dirname "$0")/.." && pwd)
snapshot=$(mktemp -d)
trap 'rm -f -- "$snapshot/fixtures/subscriptions.csv" "$snapshot/fixtures/customers.csv" "$snapshot/fixtures/installations.csv"; rmdir -- "$snapshot/fixtures" "$snapshot"' EXIT
mkdir "$snapshot/fixtures"
snapshot_checksum() {
    local name=$1 original checksum
    cp -- "$repository/fixtures/$name" "$snapshot/fixtures/$name" || return
    chmod 400 "$snapshot/fixtures/$name" || return
    checksum=$(sha256sum "$snapshot/fixtures/$name") || return
    original=$(sha256sum "$repository/fixtures/$name") || return
    if [[ "${original%% *}" != "${checksum%% *}" ]]; then
        printf 'Source changed while creating snapshot for %s\n' "$name" >&2
        return 1
    fi
    printf '%s\n' "${checksum%% *}"
}
checksum=$(snapshot_checksum subscriptions.csv)
customer_checksum=$(snapshot_checksum customers.csv)
installation_checksum=$(snapshot_checksum installations.csv)

worker_id=$(basename "$snapshot")
cd "$snapshot"
if psql -X -v ON_ERROR_STOP=1 -v checksum="$checksum" -v customer_checksum="$customer_checksum" \
    -v installation_checksum="$installation_checksum" -v worker_id="$worker_id" \
    -f "$repository/sql/run-subscriptions.sql"; then
    exit 0
else
    result=$?
    psql -X -v ON_ERROR_STOP=1 -v worker_id="$worker_id" <<'SQL'
UPDATE subscription_executions
SET status = 'failed', finished_at = clock_timestamp(), failure_reason = 'load command failed'
WHERE worker_id = :'worker_id' AND status = 'started';
SQL
    exit "$result"
fi
