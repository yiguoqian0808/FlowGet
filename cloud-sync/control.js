const ORIGIN = 'https://flowget.xn--6or.gay';
const LIMIT = 65536;
const FEATURES = new Set(['download', 'direct', 'quark', 'uc', 'douyin', 'kuaishou', 'bilibili',
  'weibo', 'xhs', 'github-release', 'dropbox', 'peertube', 'cloud-sync', 'clipboard-auto']);

function respond(body, status = 200) {
  return new Response(JSON.stringify(body), {
    status, headers: { 'Content-Type': 'application/json; charset=utf-8', 'Cache-Control': 'no-store' }
  });
}

async function allowed(request, token) {
  if (typeof token !== 'string' || token.length < 32) return false;
  const bearer = request.headers.get('Authorization') || '';
  if (!bearer.startsWith('Bearer ') || bearer.length > 200) return false;
  const encoder = new TextEncoder();
  const [left, right] = await Promise.all([bearer.slice(7), token].map(value =>
    crypto.subtle.digest('SHA-256', encoder.encode(value))));
  const actual = new Uint8Array(left);
  const expected = new Uint8Array(right);
  let mismatch = 0;
  for (let i = 0; i < actual.length; i++) mismatch |= actual[i] ^ expected[i];
  return mismatch === 0;
}

export async function requireAdmin(request, env) {
  const origin = request.headers.get('Origin');
  if (origin && origin !== ORIGIN) return respond({ error: '请求来源不受信任' }, 403);
  if (!env.FLOWGET_ADMIN_TOKEN || env.FLOWGET_ADMIN_TOKEN.length < 32) {
    return respond({ error: '后台尚未配置管理密钥' }, 503);
  }
  if (!await allowed(request, env.FLOWGET_ADMIN_TOKEN)) return respond({ error: '管理密钥无效' }, 401);
  return null;
}

async function readJson(request) {
  if (!request.body) throw new Error('缺少配置内容');
  const reader = request.body.getReader();
  const decoder = new TextDecoder('utf-8', { fatal: true });
  let length = 0;
  let body = '';
  try {
    while (true) {
      const { done, value } = await reader.read();
      if (done) break;
      length += value.byteLength;
      if (length > LIMIT) { await reader.cancel(); throw new Error('配置内容过长'); }
      body += decoder.decode(value, { stream: true });
    }
    return JSON.parse(body + decoder.decode());
  } finally {
    reader.releaseLock();
  }
}

function normalize(kind, input, old, revision) {
  if (kind === 'features') {
    if (!Array.isArray(input.disabled) || input.disabled.length > FEATURES.size ||
      input.disabled.some(key => !FEATURES.has(key))) throw new Error('存在无法识别的功能');
    return { revision, disabled: [...new Set(input.disabled)].sort() };
  }
  if (kind === 'announcements') {
    if (!Array.isArray(input.announcements) || input.announcements.length > 20) {
      throw new Error('公告最多保留 20 条');
    }
    const ids = new Set();
    const announcements = input.announcements.map(item => {
      if (!item || typeof item.id !== 'string' || !/^[0-9a-f-]{36}$/i.test(item.id) || ids.has(item.id) ||
        typeof item.title !== 'string' || !item.title.trim() || item.title.length > 100 ||
        typeof item.body !== 'string' || !item.body.trim() || item.body.length > 2000 ||
        !Array.isArray(item.versionCodes) || item.versionCodes.length < 1 || item.versionCodes.length > 30 ||
        item.versionCodes.some(code => !Number.isSafeInteger(code) || code < 1 || code > 2147483647) ||
        !['once', 'every_open'].includes(item.frequency)) {
        throw new Error('请检查公告标题、正文、目标版本和展示频率');
      }
      ids.add(item.id);
      return { id: item.id, title: item.title.trim(), body: item.body.trim(),
        versionCodes: [...new Set(item.versionCodes)].sort((a, b) => a - b), frequency: item.frequency };
    });
    return { revision, announcements };
  }
  const { versionCode, versionName, notes, forceUpdate } = input;
  const minimum = old?.minSupportedVersionCode ?? 0;
  if (!Number.isSafeInteger(versionCode) || versionCode <= 0 || versionCode > 2147483647 ||
    versionCode < Math.max(minimum, old?.versionCode ?? 0) ||
    typeof versionName !== 'string' || !versionName.trim() || versionName.length > 80 ||
    typeof notes !== 'string' || notes.length > 2000 || typeof forceUpdate !== 'boolean') {
    throw new Error('请检查版本号、版本名称和更新说明，版本号不能倒退');
  }
  const url = new URL(input.downloadUrl);
  if (url.protocol !== 'https:' || url.username || url.password || url.port ||
    !['appgallery.huawei.com', 'appgallery.cloud.huawei.com', new URL(ORIGIN).hostname].includes(url.hostname) ||
    url.href.length > 1000) throw new Error('请填写华为应用市场或 FlowGet 的 HTTPS 下载地址');
  return {
    versionCode, versionName: versionName.trim(), notes: notes.trim(), downloadUrl: url.href, forceUpdate,
    minSupportedVersionCode: forceUpdate ? versionCode : minimum
  };
}

function decode(row, kind) {
  if (row) return { revision: row.revision, config: JSON.parse(row.payload) };
  if (kind === 'features') return { revision: 1, config: { revision: 1, disabled: [] } };
  if (kind === 'announcements') return { revision: 0, config: { revision: 0, announcements: [] } };
  return { revision: 0, config: null };
}

export async function handleControl(request, env) {
  const kind = new URL(request.url).searchParams.get('config');
  if (kind !== 'features' && kind !== 'version' && kind !== 'announcements') return respond({ error: '未知配置' }, 404);
  const readPublic = request.method === 'GET' && new URL(request.url).searchParams.get('public') === '1';
  if (!readPublic) {
    if (request.method !== 'GET' && request.method !== 'PUT') return respond({ error: '不支持的操作' }, 405);
    const denied = await requireAdmin(request, env);
    if (denied) return denied;
  }
  try {
    const row = await env.DB.prepare('SELECT revision, payload FROM release_control WHERE name = ?').bind(kind).first();
    const existing = decode(row, kind);
    if (readPublic) return existing.config ? respond(existing.config) : respond({ error: '尚未下发新版' }, 404);
    if (request.method === 'GET') return respond(existing);
    let data, config;
    const next = existing.revision + 1;
    try {
      data = await readJson(request);
      if (!data || typeof data !== 'object' || !Number.isSafeInteger(data.revision)) throw new Error('请先加载配置');
      if (data.revision !== existing.revision) return respond({ error: '配置已被修改，请重新加载' }, 409);
      config = normalize(kind, data, existing.config, next);
    } catch (error) {
      return respond({ error: error.message || '配置格式不正确' }, 400);
    }
    const payload = JSON.stringify(config);
    const statement = row ? env.DB.prepare(
      'UPDATE release_control SET revision = ?, payload = ? WHERE name = ? AND revision = ?'
    ).bind(next, payload, kind, existing.revision) : env.DB.prepare(
      'INSERT OR IGNORE INTO release_control (name, revision, payload) VALUES (?, ?, ?)'
    ).bind(kind, next, payload);
    const result = await statement.run();
    if (result.meta.changes !== 1) return respond({ error: '配置已被修改，请重新加载' }, 409);
    return respond({ revision: next, config });
  } catch (_) {
    return respond({ error: '服务器繁忙，请稍后重试' }, 503);
  }
}
