-- This session owns the pipeline from stale-run detection through load commit.
SET lock_timeout = '30s';
SELECT pg_advisory_lock(17173, 1);
\ir executions.sql

UPDATE subscription_executions
SET status = 'interrupted',
    finished_at = clock_timestamp(),
    failure_reason = 'owning database session ended before completion',
    recovered_by = :'worker_id'
WHERE status = 'started' AND worker_id IS NOT NULL;

INSERT INTO subscription_executions (source_name, source_sha256, status, worker_id)
VALUES ('fixtures/subscriptions.csv', :'checksum', 'started', :'worker_id')
RETURNING id AS execution_id \gset
\echo Execution :execution_id
\ir load.sql
