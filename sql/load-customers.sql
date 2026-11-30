CREATE TABLE IF NOT EXISTS customer_dimension (
    customer_id text PRIMARY KEY,
    segment text NOT NULL CHECK (segment IN ('residential', 'business')),
    region text NOT NULL
);

CREATE TABLE IF NOT EXISTS customer_loads (
    execution_id bigint PRIMARY KEY REFERENCES subscription_executions(id),
    source_name text NOT NULL,
    source_sha256 text NOT NULL,
    accepted bigint NOT NULL,
    rejected bigint NOT NULL
);

CREATE TABLE IF NOT EXISTS customer_quarantine (
    execution_id bigint NOT NULL REFERENCES customer_loads(execution_id),
    reason text NOT NULL,
    raw_record jsonb NOT NULL
);

CREATE TEMP TABLE customer_stage (customer_id text, segment text, region text) ON COMMIT DROP;
\copy customer_stage FROM 'fixtures/customers.csv' CSV HEADER
\if :ERROR
    SELECT 1 / 0;
\endif

CREATE TEMP VIEW validated_customers AS
SELECT *, CASE
    WHEN customer_id IS NULL OR customer_id !~ '^C[0-9]{3}$' THEN 'invalid customer ID'
    WHEN segment IS NULL OR segment NOT IN ('residential', 'business') THEN 'invalid segment'
    WHEN region IS NULL OR char_length(btrim(region)) NOT BETWEEN 1 AND 80 THEN 'invalid region'
    WHEN count(*) OVER (PARTITION BY customer_id) > 1 THEN 'duplicate customer ID'
END AS reason
FROM customer_stage;

INSERT INTO customer_loads
SELECT :execution_id, 'fixtures/customers.csv', :'customer_checksum',
    count(*) FILTER (WHERE reason IS NULL), count(*) FILTER (WHERE reason IS NOT NULL)
FROM validated_customers;

INSERT INTO customer_quarantine
SELECT :execution_id, reason, jsonb_build_object('customer_id', customer_id, 'segment', segment, 'region', region)
FROM validated_customers WHERE reason IS NOT NULL;

INSERT INTO customer_dimension
SELECT customer_id, segment, btrim(region) FROM validated_customers WHERE reason IS NULL
ON CONFLICT (customer_id) DO UPDATE SET segment = EXCLUDED.segment, region = EXCLUDED.region;

CREATE OR REPLACE VIEW subscription_customer_details AS
SELECT s.*, c.segment, c.region, c.customer_id IS NOT NULL AS customer_reference_verified
FROM subscriptions s LEFT JOIN customer_dimension c USING (customer_id);
