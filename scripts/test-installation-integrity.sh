#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
sql() { psql -X -v ON_ERROR_STOP=1 "$@"; }
bash scripts/load-subscriptions.sh

# Both customers exist and the subscription update would otherwise be valid.
if sql -c "UPDATE subscriptions SET customer_id = 'C002' WHERE service_id = 'S001'"; then
    exit 1
fi
if sql -c "UPDATE installation_facts SET customer_id = 'C002' WHERE installation_id = 'I001'"; then
    exit 1
fi
[[ "$(sql -Atc "SELECT s.customer_id, i.customer_id FROM subscriptions s JOIN installation_facts i USING (service_id) WHERE i.installation_id = 'I001'")" == 'C001|C001' ]]

broken=$(mktemp -d)
trap 'rm -f -- "$broken/scripts/load-subscriptions.sh" "$broken/fixtures/"*.csv "$broken/sql/"*.sql; rmdir -- "$broken/scripts" "$broken/fixtures" "$broken/sql" "$broken"' EXIT
mkdir "$broken/scripts" "$broken/fixtures" "$broken/sql"
cp scripts/load-subscriptions.sh "$broken/scripts/"
cp fixtures/*.csv "$broken/fixtures/"
cp sql/*.sql "$broken/sql/"
printf '"unterminated\n' >> "$broken/fixtures/subscriptions.csv"

sql <<'SQL'
CREATE FUNCTION hold_failure_finalization() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    PERFORM pg_advisory_xact_lock(17173, 2);
    RETURN NEW;
END $$;
CREATE TRIGGER hold_failure_finalization BEFORE UPDATE ON subscription_executions
    FOR EACH ROW WHEN (NEW.status = 'failed') EXECUTE FUNCTION hold_failure_finalization();
SQL
PGAPPNAME=fixture-holder sql <<'SQL' &
SELECT pg_advisory_lock(17173, 2);
SELECT pg_sleep(8);
SQL
holder=$!
wait_for_advisory_state() {
    local application=$1 lock=$2 granted=$3
    for _ in {1..60}; do
        if [[ "$(sql -Atc "SELECT count(*) FROM pg_locks l JOIN pg_stat_activity a USING (pid)
            WHERE a.application_name = '$application' AND l.locktype = 'advisory'
                AND l.classid = 17173 AND l.objid = $lock AND l.granted = $granted")" == 1 ]]; then
            return 0
        fi
        sleep 0.08
    done
    return 1
}
wait_for_advisory_state fixture-holder 2 true
PGAPPNAME=fixture-failure bash "$broken/scripts/load-subscriptions.sh" &
failing=$!
wait_for_advisory_state fixture-failure 2 false
PGAPPNAME=fixture-competitor bash scripts/load-subscriptions.sh &
competitor=$!
wait_for_advisory_state fixture-competitor 1 false
[[ "$(sql -Atc "SELECT count(*) FROM subscription_executions WHERE status = 'started'")" == 1 ]]
wait "$holder"
if wait "$failing"; then exit 1; fi
wait "$competitor"
[[ "$(sql -Atc "SELECT string_agg(status, ',' ORDER BY id) FROM subscription_executions")" == 'succeeded,failed,succeeded' ]]
[[ "$(sql -Atc "SELECT count(*) FROM subscription_executions WHERE status = 'failed' AND recovered_by IS NULL AND load_id IS NULL")" == 1 ]]
[[ "$(sql -Atc 'SELECT count(*) FROM subscription_loads')" == 2 ]]
[[ "$(sql -Atc 'SELECT * FROM service_metrics')" == '2|255.00|3' ]]
