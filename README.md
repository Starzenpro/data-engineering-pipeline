# Telecom data pipeline

**[Open the live Python app ↗](https://starzenpro-telecom.streamlit.app/)** · [Instant browser version](https://starzenpro.github.io/Starzenpro/#telecom)

Reload three feeds into PostgreSQL and verify that recurring revenue stays stable. The [server app](cloud/streamlit_app.py) runs on Streamlit Community Cloud. If it is asleep, select the wake-up option and allow time for startup. Use sample data only. Temporary state can reset.

Load synthetic customer, subscription and installation records into PostgreSQL. The reporting dashboard connects business metrics to the ingestion runs that produced them.

![PostgreSQL dashboard showing two successful loads and stable subscription metrics](docs/demo.jpg)

## Run locally

Install PostgreSQL 16 server and client tools on Linux. Run as a regular user with `initdb`, `pg_ctl`, `psql` and `sha256sum` on PATH. Run these commands from the repository root in a Bash terminal with Python 3.12.

```bash
python -m venv .venv
source .venv/bin/activate
python -m pip install -r reporting-requirements.txt
bash demo.sh
```

Open the [report](http://127.0.0.1:8090/) or [JSON endpoint](http://127.0.0.1:8090/api/report). The demo creates a temporary cluster on a private Unix socket, loads the fixture twice and checks the totals after each run. Press Ctrl+C to stop the server and remove the temporary cluster.

## What to verify

| Check | Expected result |
| --- | --- |
| Execution history | Two successful managed runs |
| Subscription totals | Four stored records and two active customers |
| Monthly recurring revenue | 255.00 synthetic currency units after both runs |
| Data quality | Three quarantined subscriptions and zero unresolved customer references |
| Installation progress | Two of three completed |

The [CI workflow](.github/workflows/pipeline.yml) also tests failed loads, concurrency and recovery. Use the following instructions only for a separate, disposable database.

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

Run `bash scripts/load-subscriptions.sh` for the managed load. It snapshots
each fixture in a private temporary directory, verifies each source against
the snapshot and loads those same bytes. The execution keeps the byte hashes
and the subscription load keeps the distinct canonical staging fingerprint.

The PostgreSQL session holds a pipeline-specific advisory lock from recovery
through commit. A later worker marks a prior unfinished managed execution
interrupted only after acquiring that lock, and records who recovered it.
When the load transaction fails, the same session records the failure
before releasing the lock. A lost session before finalization remains
recoverable as interrupted.
Legacy rows lack ownership evidence and require operator review. Use the
managed wrapper for all concurrent workers. Direct `sql/load.sql` runs are
available for isolated baseline demonstrations.

Customer rows are staged, validated and upserted by customer ID. The synthetic
fixture yields five accepted customer records and one quarantined record per
load. `customer_loads` records the source hash and counts by execution.
`subscription_customer_details` joins subscriptions to their customer
dimension and flags unresolved references, including historical rows.

Installation facts reference the subscription's service and customer as a
pair. The database rejects reassignment of a subscription while an
installation references its current owner. Applying this constraint to an
existing store validates historical pairs and stops the load if any
are inconsistent. Completion dates must be valid ISO calendar dates. The fixture
loads three facts and quarantines one mismatched customer and service.
Installation source hashes, counts and quarantines are linked to the
managed execution.

Run `bash scripts/test-recovery.sh` against an empty synthetic database to
exercise active execution protection, concurrent recovery, customer lineage,
and rerun behavior.

## Reporting

After a managed load, install `reporting-requirements.txt` and run
`uvicorn reporting:app --host 127.0.0.1 --port 8000` with the same PostgreSQL
connection environment. Use a reporting database account with SELECT access
to the views and execution tables. The API uses a read-only transaction.
Open the root dashboard or query `GET /api/report?limit=20`.

| Metric | Definition |
| --- | --- |
| Active customers | Distinct customer IDs with an active subscription |
| Monthly recurring revenue | Sum of monthly fees for active subscriptions in synthetic currency units |
| Quarantined subscriptions | Count of distinct rejected subscription records retained in quarantine |
| Unresolved customer references | Stored subscriptions with no matching customer dimension record |
| Completed installations | Count of completed installation facts out of all stored installation facts |
| Recent runs | Most recent managed executions and associated per-feed acceptance counts |

```mermaid
flowchart LR
    Sources["Versioned telecom fixtures"] --> Snapshot["Verified input snapshots"]
    Snapshot --> Stage["Temporary PostgreSQL staging"]
    Stage --> Validation["Validation and duplicate checks"]
    Validation --> Quarantine["Feed-specific quarantines"]
    Validation --> Data["Subscriptions and customer dimension"]
    Data --> Views["Metrics and customer relationship views"]
    Views --> API["Read-only reporting API"]
    History["Execution and lineage tables"] --> API
    API --> Desk["Reporting dashboard"]
```

```mermaid
erDiagram
    SUBSCRIPTION_EXECUTIONS ||--o| SUBSCRIPTION_LOADS : "committed load ID"
    SUBSCRIPTION_EXECUTIONS ||--o| CUSTOMER_LOADS : "execution ID"
    CUSTOMER_LOADS ||--o{ CUSTOMER_QUARANTINE : "execution ID"
    CUSTOMER_DIMENSION ||..o{ SUBSCRIPTIONS : "customer ID via view"
    CUSTOMER_DIMENSION ||--o{ INSTALLATION_FACTS : "customer ID"
    SUBSCRIPTIONS ||--o{ INSTALLATION_FACTS : "service ID"
    SUBSCRIPTION_EXECUTIONS ||--o| INSTALLATION_LOADS : "execution ID"
    INSTALLATION_LOADS ||--o{ INSTALLATION_QUARANTINE : "execution ID"
```

`subscriptions.service_id` and `customer_dimension.customer_id` are source
business keys. `subscriptions.monthly_fee` is a fixed-scale numeric field.
`customer_dimension.segment` and `region` describe the customer. The
execution records store start, completion, outcome, and worker attribution.
Each customer load holds its raw-source hash and quarantine counts.
