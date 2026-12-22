const UPSTREAM = 'https://flowget-cloud-sync.flowget.workers.dev/v1/metrics';

export async function onRequest({ request }) {
  if (request.method !== 'GET' && request.method !== 'POST') {
    return new Response('{"error":"不支持的操作"}', {
      status: 405, headers: { 'Content-Type': 'application/json; charset=utf-8', 'Cache-Control': 'no-store' }
    });
  }
  try {
    const headers = {};
    for (const name of ['Authorization', 'Origin', 'Content-Type']) {
      const value = request.headers.get(name);
      if (value) headers[name] = value;
    }
    const options = { method: request.method, headers, redirect: 'error' };
    if (request.method === 'POST') {
      const body = await request.text();
      if (body.length > 4096) return new Response('{"error":"数据过长"}', { status: 413 });
      options.body = body;
    }
    const upstream = await fetch(UPSTREAM + new URL(request.url).search, options);
    return new Response(upstream.body, {
      status: upstream.status,
      headers: { 'Content-Type': 'application/json; charset=utf-8', 'Cache-Control': 'no-store' }
    });
  } catch (_) {
    return new Response('{"error":"服务器繁忙，请稍后重试"}', {
      status: 503, headers: { 'Content-Type': 'application/json; charset=utf-8', 'Cache-Control': 'no-store' }
    });
  }
}
