const refresh = document.querySelector('#refresh');
const message = document.querySelector('#message');
const metrics = document.querySelector('#metrics');
const runs = document.querySelector('#runs');

async function load() {
  refresh.disabled = true;
  message.textContent = 'Loading database metrics…';
  try {
    const response = await fetch('/api/report', { signal: AbortSignal.timeout(10000) });
    if (!response.ok) throw new Error(`HTTP ${response.status}`);
    const data = await response.json();
    metrics.replaceChildren();
    for (const [label, value] of Object.entries({
      'Active customers': data.metrics.active_customers,
      'Monthly recurring revenue (synthetic)': data.metrics.recurring_revenue,
      'Subscription records': data.quality.subscriptions,
      'Quarantined subscriptions': data.metrics.rejected_records,
      'Unresolved customer references': data.quality.unresolved_customer_references,
      'Completed installations': `${data.installations.completed} / ${data.installations.registered}`,
    })) {
      const group = document.createElement('div');
      for (const [tag, text] of [['dt', label], ['dd', value]]) {
        const item = document.createElement(tag);
        item.textContent = text;
        group.append(item);
      }
      metrics.append(group);
    }
    runs.replaceChildren();
    for (const run of data.runs) {
      const row = runs.insertRow();
      const values = [run.id, run.status, new Date(run.started_at).toLocaleString(),
        run.subscriptions_accepted, run.subscriptions_rejected, run.customers_accepted, run.customers_rejected,
        run.installations_accepted, run.installations_rejected];
      for (const value of values) row.insertCell().textContent = value ?? '—';
    }
    message.textContent = data.runs.length ? '' : 'No managed executions recorded.';
  } catch (error) {
    message.textContent = `Could not read reporting data (${error.message}). Run the managed load first.`;
  } finally {
    refresh.disabled = false;
  }
}
refresh.addEventListener('click', load);
load();
