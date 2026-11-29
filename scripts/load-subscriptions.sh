#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
source_file=fixtures/subscriptions.csv
checksum=$(sha256sum "$source_file")
checksum=${checksum%% *}
psql -X -v ON_ERROR_STOP=1 -f sql/executions.sql
execution_id=$(psql -X -Atq -v ON_ERROR_STOP=1 -v checksum="$checksum" <<'SQL'
INSERT INTO subscription_executions (source_name, source_sha256, status)
VALUES ('fixtures/subscriptions.csv', :'checksum', 'started')
RETURNING id;
SQL
)
printf 'Execution %s\n' "$execution_id"
if psql -X -v ON_ERROR_STOP=1 -v execution_id="$execution_id" -f sql/load.sql; then
    exit 0
else
    result=$?
    psql -X -v ON_ERROR_STOP=1 -v execution_id="$execution_id" <<'SQL'
UPDATE subscription_executions
SET status = 'failed', finished_at = clock_timestamp(), failure_reason = 'load command failed'
WHERE id = :execution_id AND status = 'started';
SQL
    exit "$result"
fi
