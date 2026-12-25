const UPSTREAM = 'https://flowget-cloud-sync.flowget.workers.dev/v1/control';

export async function onRequest({ request }) {
  try {
    const headers = {};
    for (const key of ['Authorization', 'Origin', 'Content-Type']) {
      const value = request.headers.get(key);
      if (value) headers[key] = value;
    }
    const options = { method: request.method, headers, redirect: 'error' };
    if (request.method === 'PUT') {
      const body = await request.text();
      if (new TextEncoder().encode(body).length > 65536) return new Response('配置内容过长', { status: 413 });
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
