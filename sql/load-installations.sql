CREATE TABLE IF NOT EXISTS installation_facts (
    installation_id text PRIMARY KEY,
    customer_id text NOT NULL REFERENCES customer_dimension(customer_id),
    service_id text NOT NULL REFERENCES subscriptions(service_id),
    status text NOT NULL CHECK (status IN ('scheduled', 'completed', 'cancelled')),
    completed_on date,
    CHECK ((status = 'completed') = (completed_on IS NOT NULL))
);

CREATE UNIQUE INDEX IF NOT EXISTS subscriptions_service_customer_key
    ON subscriptions(service_id, customer_id);

DO $$
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM pg_constraint
        WHERE conrelid = 'installation_facts'::regclass AND conname = 'installation_subscription_owner_fk'
    ) THEN
        ALTER TABLE installation_facts ADD CONSTRAINT installation_subscription_owner_fk
            FOREIGN KEY (service_id, customer_id) REFERENCES subscriptions(service_id, customer_id);
    END IF;
END $$;

CREATE TABLE IF NOT EXISTS installation_loads (
    execution_id bigint PRIMARY KEY REFERENCES subscription_executions(id),
    source_name text NOT NULL,
    source_sha256 text NOT NULL,
    accepted bigint NOT NULL,
    rejected bigint NOT NULL
);

CREATE TABLE IF NOT EXISTS installation_quarantine (
    execution_id bigint NOT NULL REFERENCES installation_loads(execution_id),
    reason text NOT NULL,
    raw_record jsonb NOT NULL
);

CREATE TEMP TABLE installation_stage (
    installation_id text, customer_id text, service_id text, status text, completed_on text
) ON COMMIT DROP;
\copy installation_stage FROM 'fixtures/installations.csv' CSV HEADER
\if :ERROR
    SELECT 1 / 0;
\endif

CREATE TEMP VIEW validated_installations AS
SELECT i.*, CASE
    WHEN i.installation_id IS NULL OR i.installation_id !~ '^I[0-9]{3}$' THEN 'invalid installation ID'
    WHEN count(*) OVER (PARTITION BY i.installation_id) > 1 THEN 'duplicate installation ID'
    WHEN s.service_id IS NULL OR c.customer_id IS NULL THEN 'unverified customer and service relationship'
    WHEN i.status IS NULL OR i.status NOT IN ('scheduled', 'completed', 'cancelled') THEN 'invalid status'
    WHEN i.status = 'completed' AND (
        i.completed_on IS NULL OR i.completed_on !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$'
        OR NOT pg_input_is_valid(i.completed_on, 'date')
    ) THEN 'invalid completion date'
    WHEN i.status <> 'completed' AND i.completed_on IS NOT NULL THEN 'unexpected completion date'
END AS reason
FROM installation_stage i
LEFT JOIN subscriptions s ON (i.service_id, i.customer_id) = (s.service_id, s.customer_id)
LEFT JOIN customer_dimension c ON c.customer_id = i.customer_id;

INSERT INTO installation_loads
SELECT :execution_id, 'fixtures/installations.csv', :'installation_checksum',
    count(*) FILTER (WHERE reason IS NULL), count(*) FILTER (WHERE reason IS NOT NULL)
FROM validated_installations;

INSERT INTO installation_quarantine
SELECT :execution_id, i.reason, to_jsonb(i) - 'reason'
FROM validated_installations i WHERE i.reason IS NOT NULL;

INSERT INTO installation_facts
SELECT installation_id, customer_id, service_id, status,
    CASE WHEN reason IS NULL THEN completed_on::date END
FROM validated_installations WHERE reason IS NULL
ON CONFLICT (installation_id) DO UPDATE SET customer_id = EXCLUDED.customer_id,
    service_id = EXCLUDED.service_id, status = EXCLUDED.status, completed_on = EXCLUDED.completed_on;
