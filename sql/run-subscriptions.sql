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
-- Keep this session (and its advisory lock) after a load error. SQL errors
-- abort the load transaction and COMMIT ends that aborted transaction.
\set ON_ERROR_ROLLBACK off
\set ON_ERROR_STOP off
\ir load.sql
\set ON_ERROR_STOP on

SELECT status = 'succeeded' AS load_succeeded
FROM subscription_executions WHERE id = :execution_id \gset
\if :load_succeeded
\else
SET lock_timeout = 0;
UPDATE subscription_executions
SET status = 'failed', finished_at = clock_timestamp(), failure_reason = 'load command failed'
WHERE id = :execution_id AND status = 'started';
DO $$ BEGIN RAISE EXCEPTION 'Managed load failed; see preceding errors'; END $$;
\endif
