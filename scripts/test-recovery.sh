#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
psql -X -v ON_ERROR_STOP=1 -f sql/executions.sql
psql -X -v ON_ERROR_STOP=1 <<'SQL' &
SELECT pg_advisory_lock(17173, 1);
INSERT INTO subscription_executions (source_name, source_sha256, status, worker_id)
VALUES ('recovery-test', 'synthetic', 'started', 'recovery-test-owner');
SELECT pg_sleep(4);
SQL
owner=$!
for _ in {1..40}; do
    if [[ "$(psql -X -Atc "SELECT count(*) FROM subscription_executions WHERE worker_id = 'recovery-test-owner'")" == 1 ]]; then
        break
    fi
    sleep 0.1
done
[[ "$(psql -X -Atc "SELECT status FROM subscription_executions WHERE worker_id = 'recovery-test-owner'")" == started ]]
bash scripts/load-subscriptions.sh &
first=$!
bash scripts/load-subscriptions.sh &
second=$!
sleep 0.5
[[ "$(psql -X -Atc "SELECT status FROM subscription_executions WHERE worker_id = 'recovery-test-owner'")" == started ]]
wait "$owner"
wait "$first"
wait "$second"
[[ "$(psql -X -Atc "SELECT count(*) FROM subscription_executions WHERE worker_id = 'recovery-test-owner' AND status = 'interrupted' AND recovered_by IS NOT NULL")" == 1 ]]
[[ "$(psql -X -Atc "SELECT count(*) FROM customer_loads WHERE accepted = 5 AND rejected = 1")" == 2 ]]
[[ "$(psql -X -Atc "SELECT count(*) FROM installation_loads WHERE accepted = 3 AND rejected = 1")" == 2 ]]
[[ "$(psql -X -Atc "SELECT count(*) FROM installation_facts WHERE status = 'completed'")" == 2 ]]
[[ "$(psql -X -Atc "SELECT count(*) FROM subscription_customer_details WHERE customer_reference_verified")" == 4 ]]
[[ "$(psql -X -Atc 'SELECT * FROM service_metrics')" == '2|255.00|3' ]]

test_dir=$(mktemp -d)
trap 'rm -f -- "$test_dir/scripts/load-subscriptions.sh" "$test_dir/fixtures/"*.csv "$test_dir/bin/sha256sum"; rmdir -- "$test_dir/scripts" "$test_dir/fixtures" "$test_dir/bin" "$test_dir"' EXIT
mkdir "$test_dir/scripts" "$test_dir/fixtures" "$test_dir/bin"
cp scripts/load-subscriptions.sh "$test_dir/scripts/"
cp fixtures/*.csv "$test_dir/fixtures/"
export PIPELINE_TEST_SHA=$(command -v sha256sum)
export PIPELINE_TEST_SOURCE="$test_dir/fixtures/subscriptions.csv"
cat > "$test_dir/bin/sha256sum" <<'SH'
#!/usr/bin/env bash
if [[ "$1" == "$PIPELINE_TEST_SOURCE" ]]; then
    printf '\n' >> "$1"
fi
exec "$PIPELINE_TEST_SHA" "$@"
SH
chmod +x "$test_dir/bin/sha256sum"
if output=$(PATH="$test_dir/bin:$PATH" bash "$test_dir/scripts/load-subscriptions.sh" 2>&1); then
    printf '%s\n' 'Expected the changed source to be rejected' >&2
    exit 1
fi
[[ "$output" == *"Source changed while creating snapshot for subscriptions.csv"* ]]
[[ "$(psql -X -Atc 'SELECT count(*) FROM subscription_executions')" == 3 ]]
