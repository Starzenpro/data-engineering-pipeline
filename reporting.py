"""Loopback dashboard and read-only reports for the synthetic telecom data."""
from contextlib import closing
from pathlib import Path
from typing import Annotated

from fastapi import FastAPI, HTTPException, Query
from fastapi.responses import FileResponse
from fastapi.staticfiles import StaticFiles
import psycopg
from psycopg.rows import dict_row

web = Path(__file__).with_name("reporting_web")
app = FastAPI(title="Telecom ingestion reporting")
app.mount("/assets", StaticFiles(directory=web), name="reporting_assets")


@app.get("/api/report")
def report(limit: Annotated[int, Query(ge=1, le=100)] = 20):
    try:
        with closing(psycopg.connect(connect_timeout=3, row_factory=dict_row, options="-c statement_timeout=3000")) as db:
            with db.transaction():
                db.execute("SET TRANSACTION ISOLATION LEVEL REPEATABLE READ, READ ONLY")
                metrics = db.execute("SELECT * FROM service_metrics").fetchone()
                metrics["recurring_revenue"] = str(metrics["recurring_revenue"])
                quality = db.execute("""
                    SELECT count(*) AS subscriptions,
                        count(*) FILTER (WHERE NOT customer_reference_verified) AS unresolved_customer_references
                    FROM subscription_customer_details
                """).fetchone()
                installations = db.execute("""
                    SELECT count(*) AS registered, count(*) FILTER (WHERE status = 'completed') AS completed
                    FROM installation_facts
                """).fetchone()
                runs = db.execute("""
                    SELECT e.id, e.status, e.started_at, e.finished_at, e.failure_reason,
                        s.accepted_rows AS subscriptions_accepted, s.rejected_rows AS subscriptions_rejected,
                        c.accepted AS customers_accepted, c.rejected AS customers_rejected,
                        i.accepted AS installations_accepted, i.rejected AS installations_rejected
                    FROM subscription_executions e
                    LEFT JOIN subscription_loads s ON e.load_id = s.execution_id
                    LEFT JOIN customer_loads c ON e.id = c.execution_id
                    LEFT JOIN installation_loads i ON e.id = i.execution_id
                    ORDER BY e.id DESC LIMIT %s
                """, (limit,)).fetchall()
                return {"metrics": metrics, "quality": quality, "installations": installations, "runs": runs}
    except psycopg.Error:
        raise HTTPException(503, "Reporting data unavailable. Run the managed synthetic ingestion first.") from None


@app.get("/", include_in_schema=False)
def dashboard():
    return FileResponse(web / "index.html")
