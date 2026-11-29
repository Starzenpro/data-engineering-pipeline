# Enterprise-Data-Engineering-Pipeline-Automated-ETL-for-Business-Intelligence
Building a production-grade data pipeline that transforms raw data into actionable business insights

## Synthetic telecom subscription pipeline

From the repository root, set PGHOST, PGUSER and PGDATABASE for an
isolated PostgreSQL 16 database. Run psql -v ON_ERROR_STOP=1 -f sql/load.sql.
The loader imports the versioned CSV fixture into temporary raw staging,
validates fields and duplicate service IDs, quarantines invalid rows and
upserts valid records by service ID. service_metrics reports distinct active
customers, recurring revenue in synthetic currency units and rejected records.

Run the same command twice. Both runs should report two active customers,
255.00 in recurring revenue and three quarantined records. The database
transaction rolls back if the load fails. Earlier rejected records remain
in quarantine for review. The fixture contains synthetic subscriptions only.

Query subscription_loads for committed executions and per-run record counts.
The SHA-256 identifies the sorted canonical JSON records received in staging.
Reordering rows or changing CSV formatting leaves this fingerprint stable.
Each successful rerun adds an execution row. The subscription and quarantine
tables retain their existing duplicate protection. The history row commits with
its data changes, so an aborted load leaves no success row.

PostgreSQL 16 stages CSV fields as text and stores invalid JSON fields as
JSON strings in quarantine. Required fields must have their native JSON
types. CSV framing errors still abort the load transaction.

Run bash scripts/load-subscriptions.sh from a checkout with an immutable
source fixture for the duration of the load. The wrapper records the source
file SHA-256 separately from the staging fingerprint and links successful
executions to their committed counts. CSV framing failures roll back data
and leave a separate failed execution row. If the wrapper is interrupted,
confirm it and its psql process have stopped, then mark the affected started
row interrupted before rerunning. Interrupted runs are reconciled manually.
