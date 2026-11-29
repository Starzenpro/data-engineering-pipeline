BEGIN;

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

CREATE TEMP TABLE incoming (raw_record jsonb NOT NULL) ON COMMIT DROP;
\copy incoming FROM 'fixtures/subscriptions.csv' CSV HEADER

CREATE TEMP VIEW validated AS
SELECT raw_record,
       CASE
           WHEN coalesce(raw_record->>'service_id', '') !~ '^S[0-9]{3}$' THEN 'invalid service id'
           WHEN coalesce(raw_record->>'customer_id', '') !~ '^C[0-9]{3}$' THEN 'invalid customer id'
           WHEN coalesce(raw_record->>'active', '') NOT IN ('true', 'false') THEN 'invalid active flag'
           WHEN coalesce(raw_record->>'monthly_fee', '') !~ '^[0-9]{1,8}(\.[0-9]{1,2})?$' THEN 'invalid fee'
           WHEN count(*) OVER (PARTITION BY raw_record->>'service_id') > 1 THEN 'duplicate service id'
       END AS reason
FROM incoming;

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

COMMIT;
TABLE service_metrics;
