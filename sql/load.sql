BEGIN;

\if :{?execution_id}
SELECT EXISTS (
    SELECT 1 FROM subscription_executions WHERE id = :execution_id AND status = 'started' FOR UPDATE
) AS execution_started \gset
\if :execution_started
\else
SELECT 1 / 0;
\endif
\endif

CREATE TABLE IF NOT EXISTS subscriptions (
    service_id text PRIMARY KEY,
    customer_id text NOT NULL,
    active boolean NOT NULL,
    monthly_fee numeric(10, 2) NOT NULL CHECK (monthly_fee >= 0)
);

CREATE TABLE IF NOT EXISTS quarantine (
    reason text NOT NULL,
    raw_record jsonb PRIMARY KEY
);

CREATE TABLE IF NOT EXISTS subscription_loads (
    execution_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    source_name text NOT NULL,
    staged_sha256 text NOT NULL,
    started_at timestamptz NOT NULL,
    completed_at timestamptz NOT NULL,
    source_rows bigint NOT NULL,
    accepted_rows bigint NOT NULL,
    rejected_rows bigint NOT NULL,
    CHECK (source_rows = accepted_rows + rejected_rows)
);

CREATE TEMP TABLE incoming (raw_text text NOT NULL) ON COMMIT DROP;
\copy incoming FROM 'fixtures/subscriptions.csv' CSV HEADER
\if :ERROR
    SELECT 1 / 0; -- Also abort if psql failed to open a local file.
\endif

CREATE TEMP VIEW validated AS
WITH parsed AS (
    SELECT CASE WHEN pg_input_is_valid(raw_text, 'jsonb') THEN raw_text::jsonb
                ELSE to_jsonb(raw_text) END AS raw_record,
           NOT pg_input_is_valid(raw_text, 'jsonb') AS malformed
    FROM incoming
)
SELECT raw_record,
       CASE
           WHEN malformed THEN 'malformed json'
           WHEN jsonb_typeof(raw_record) <> 'object' THEN 'expected json object'
           WHEN jsonb_typeof(raw_record->'service_id') IS DISTINCT FROM 'string' THEN 'invalid service id type'
           WHEN jsonb_typeof(raw_record->'customer_id') IS DISTINCT FROM 'string' THEN 'invalid customer id type'
           WHEN jsonb_typeof(raw_record->'active') IS DISTINCT FROM 'boolean' THEN 'invalid active flag type'
           WHEN jsonb_typeof(raw_record->'monthly_fee') IS DISTINCT FROM 'number' THEN 'invalid fee type'
           WHEN coalesce(raw_record->>'service_id', '') !~ '^S[0-9]{3}$' THEN 'invalid service id'
           WHEN coalesce(raw_record->>'customer_id', '') !~ '^C[0-9]{3}$' THEN 'invalid customer id'
           WHEN coalesce(raw_record->>'active', '') NOT IN ('true', 'false') THEN 'invalid active flag'
           WHEN coalesce(raw_record->>'monthly_fee', '') !~ '^[0-9]{1,8}(\.[0-9]{1,2})?$' THEN 'invalid fee'
           WHEN count(*) OVER (PARTITION BY raw_record->>'service_id') > 1 THEN 'duplicate service id'
       END AS reason
FROM parsed;

INSERT INTO quarantine
SELECT DISTINCT reason, raw_record FROM validated WHERE reason IS NOT NULL
ON CONFLICT (raw_record) DO UPDATE SET reason = EXCLUDED.reason;

INSERT INTO subscriptions
SELECT raw_record->>'service_id',
       raw_record->>'customer_id',
       (raw_record->>'active')::boolean,
       (raw_record->>'monthly_fee')::numeric
FROM validated WHERE reason IS NULL
ON CONFLICT (service_id) DO UPDATE SET
    customer_id = EXCLUDED.customer_id,
    active = EXCLUDED.active,
    monthly_fee = EXCLUDED.monthly_fee;

CREATE OR REPLACE VIEW service_metrics AS
SELECT count(DISTINCT customer_id) FILTER (WHERE active) AS active_customers,
       coalesce(sum(monthly_fee) FILTER (WHERE active), 0) AS recurring_revenue,
       (SELECT count(*) FROM quarantine) AS rejected_records
FROM subscriptions;

\if :{?customer_checksum}
\ir load-customers.sql
\endif
\if :{?installation_checksum}
\ir load-installations.sql
\endif

INSERT INTO subscription_loads
    (source_name, staged_sha256, started_at, completed_at, source_rows, accepted_rows, rejected_rows)
SELECT 'fixtures/subscriptions.csv',
       encode(sha256(convert_to(coalesce(string_agg(raw_record::text, E'\n' ORDER BY raw_record::text COLLATE "C"), ''), 'UTF8')), 'hex'),
       transaction_timestamp(), clock_timestamp(), count(*),
       count(*) FILTER (WHERE reason IS NULL), count(*) FILTER (WHERE reason IS NOT NULL)
FROM validated
RETURNING execution_id AS committed_load_id \gset

\if :{?execution_id}
\if :{?committed_load_id}
UPDATE subscription_executions
SET status = 'succeeded', finished_at = clock_timestamp(), load_id = :committed_load_id
WHERE id = :execution_id;
\endif
\endif

COMMIT;
TABLE service_metrics;
