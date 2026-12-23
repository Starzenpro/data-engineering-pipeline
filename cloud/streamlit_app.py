import atexit
import os
from pathlib import Path
import subprocess
import tempfile
import threading
import pgserver
import streamlit as st
from backend import Backend, ROOT, header


def load():
    subprocess.run(["bash", "scripts/load-subscriptions.sh"], cwd=ROOT, check=True,
                   timeout=90, stdout=subprocess.DEVNULL)


@st.cache_resource
def start():
    directory = tempfile.TemporaryDirectory()
    root = Path(directory.name)
    binary = Path(pgserver.__file__).parent / "pginstall/bin"
    os.environ.update(PATH=str(binary)+os.pathsep+os.environ["PATH"], PGHOST=str(root),
                      PGUSER="demo", PGDATABASE="postgres", PGPORT="5432")
    for key in ("PGHOSTADDR", "PGSERVICE", "PGSERVICEFILE", "PGOPTIONS"):
        os.environ.pop(key, None)
    db = str(root / "db")
    subprocess.run(["initdb", "-U", "demo", "-D", db, "-A", "trust", "--no-locale", "-E", "UTF8"],
                   check=True, timeout=60, stdout=subprocess.DEVNULL)
    ctl = [str(binary / "pg_ctl"), "-D", db, "-w"]
    subprocess.run(ctl + ["-l", str(root / "server.log"), "-o", f"-k {root} -c listen_addresses='' -c shared_buffers=32MB", "start"], check=True, timeout=90)
    atexit.register(subprocess.run, ctl + ["-m", "fast", "stop"])
    load()
    from reporting import app
    return Backend(app), threading.Lock(), directory


header("Telecom pipeline", "Run the managed ingestion job against PostgreSQL 16. Compare subscription totals across loads in the shared synthetic database.")
api, lock, directory = start()
if st.button("Load all three feeds again", type="primary"):
    with lock:
        load()
    st.success("Load committed. Check the newest execution below.")
report = api.request("/api/report?limit=10")
a, b, c = st.columns(3)
a.metric("Recurring revenue", report["metrics"]["recurring_revenue"])
b.metric("Stored subscriptions", report["quality"]["subscriptions"])
c.metric("Completed installations", report["installations"]["completed"])
st.subheader("Managed executions")
st.dataframe(report["runs"])
with st.expander("Database report"):
    st.json(report)
