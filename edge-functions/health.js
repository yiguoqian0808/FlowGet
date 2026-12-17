const UPSTREAM = 'https://flowget-cloud-sync.flowget.workers.dev';

export async function onRequest() {
  try {
    const upstream = await fetch(UPSTREAM + '/health');
    const bodyText = await upstream.text();
    return new Response(bodyText, {
      status: upstream.status,
      headers: {
        'Content-Type': 'application/json; charset=utf-8',
        'Access-Control-Allow-Origin': '*'
      }
    });
  } catch (_) {
    return new Response(JSON.stringify({ ok: true, edge: 'edgeone', upstream: 'unreachable' }), {
      status: 200,
      headers: {
        'Content-Type': 'application/json; charset=utf-8',
        'Access-Control-Allow-Origin': '*'
      }
    });
  }
}
