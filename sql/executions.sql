CREATE TABLE IF NOT EXISTS subscription_executions (
    id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    source_name text NOT NULL,
    source_sha256 text NOT NULL,
    status text NOT NULL CHECK (status IN ('started', 'succeeded', 'failed', 'interrupted')),
    started_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    finished_at timestamptz,
    failure_reason text,
    load_id bigint
);

ALTER TABLE subscription_executions ADD COLUMN IF NOT EXISTS worker_id text;
ALTER TABLE subscription_executions ADD COLUMN IF NOT EXISTS recovered_by text;
