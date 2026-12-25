import { requireAdmin } from './control.js';

const DAY_MS = 86400000;
const CHINA_OFFSET_MS = 8 * 60 * 60 * 1000;
const MAX_BODY_BYTES = 4096;
const EVENT_ID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

function respond(body, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { 'Content-Type': 'application/json; charset=utf-8', 'Cache-Control': 'no-store' }
  });
}

function chinaDay(time = Date.now()) {
  return new Date(time + CHINA_OFFSET_MS).toISOString().slice(0, 10);
}

function validDay(value, today) {
  if (typeof value !== 'string' || !/^\d{4}-\d{2}-\d{2}$/.test(value)) return false;
  const parsed = Date.parse(value + 'T00:00:00Z');
  const current = Date.parse(today + 'T00:00:00Z');
  return Number.isFinite(parsed) && new Date(parsed).toISOString().slice(0, 10) === value &&
    parsed <= current && current - parsed <= 90 * DAY_MS;
}

async function readBody(request) {
  if (!request.body) throw new Error('缺少数据');
  const reader = request.body.getReader();
  const decoder = new TextDecoder('utf-8', { fatal: true });
  let size = 0;
  let text = '';
  try {
    while (true) {
      const { done, value } = await reader.read();
      if (done) break;
      size += value.byteLength;
      if (size > MAX_BODY_BYTES) {
        await reader.cancel();
        throw new Error('数据过长');
      }
      text += decoder.decode(value, { stream: true });
    }
    return JSON.parse(text + decoder.decode());
  } finally {
    reader.releaseLock();
  }
}

async function record(request, env) {
  let body;
  try {
    body = await readBody(request);
  } catch (_) {
    return respond({ error: '统计数据格式错误' }, 400);
  }
  const accountId = typeof body?.accountId === 'string' ? body.accountId.trim() : '';
  const events = body?.events;
  const today = chinaDay();
  if (!accountId || accountId.length > 128 || /[\u0000-\u001f]/.test(accountId) ||
    !Array.isArray(events) || events.length > 25 ||
    events.some(item => !item || !EVENT_ID.test(item.id) || !validDay(item.day, today))) {
    return respond({ error: '统计数据格式错误' }, 400);
  }
  const statements = [
    env.DB.prepare('INSERT OR IGNORE INTO analytics_users (account_id, first_seen_day) VALUES (?, ?)')
      .bind(accountId, today),
    env.DB.prepare('INSERT OR IGNORE INTO analytics_daily_active (day, account_id) VALUES (?, ?)')
      .bind(today, accountId)
  ];
  for (const item of events) {
    statements.push(env.DB.prepare(
      'INSERT OR IGNORE INTO analytics_parse_events (event_id, day, account_id) VALUES (?, ?, ?)'
    ).bind(item.id, item.day, accountId));
  }
  await env.DB.batch(statements);
  return respond({ ok: true });
}

function counts(rows) {
  const out = new Map();
  for (const row of rows?.results || []) out.set(row.day, Number(row.total) || 0);
  return out;
}

async function dashboard(request, env) {
  const rawDays = new URL(request.url).searchParams.get('days') || '30';
  const days = Number(rawDays);
  if (!Number.isInteger(days) || days < 1 || days > 90) return respond({ error: '日期范围无效' }, 400);
  const [meta, users, parsed, active, added] = await Promise.all([
    env.DB.prepare("SELECT value FROM analytics_meta WHERE name = 'tracking_since'").first(),
    env.DB.prepare(`SELECT COUNT(*) AS total FROM (
      SELECT account_id FROM analytics_users
      UNION SELECT account_id FROM account_sync WHERE account_id <> ''
      UNION SELECT account_id FROM download_history WHERE account_id <> ''
    )`).first(),
    env.DB.prepare('SELECT day, COUNT(*) AS total FROM analytics_parse_events GROUP BY day').all(),
    env.DB.prepare('SELECT day, COUNT(*) AS total FROM analytics_daily_active GROUP BY day').all(),
    env.DB.prepare('SELECT first_seen_day AS day, COUNT(*) AS total FROM analytics_users WHERE first_seen_day IS NOT NULL GROUP BY first_seen_day').all()
  ]);
  if (!meta?.value) return respond({ error: '统计尚未初始化' }, 503);
  const today = chinaDay();
  const start = Math.max(Date.parse(meta.value + 'T00:00:00Z'),
    Date.parse(today + 'T00:00:00Z') - (days - 1) * DAY_MS);
  const parseCounts = counts(parsed);
  const activeCounts = counts(active);
  const newCounts = counts(added);
  const totalUsers = Number(users?.total) || 0;
  const records = [];
  for (let dayMs = start; dayMs <= Date.parse(today + 'T00:00:00Z'); dayMs += DAY_MS) {
    const day = new Date(dayMs).toISOString().slice(0, 10);
    records.push({
      day,
      parses: parseCounts.get(day) || 0,
      activeUsers: activeCounts.get(day) || 0,
      newUsers: newCounts.get(day) || 0
    });
  }
  let runningUsers = totalUsers - records.reduce((sum, item) => sum + item.newUsers, 0);
  for (const item of records) {
    runningUsers += item.newUsers;
    item.totalUsers = runningUsers;
  }
  return respond({ trackingSince: meta.value, today, totalUsers, days: records });
}

export async function handleMetrics(request, env) {
  try {
    if (request.method === 'GET') {
      const denied = await requireAdmin(request, env);
      return denied || await dashboard(request, env);
    }
    if (request.method === 'POST') return await record(request, env);
    return respond({ error: '不支持的操作' }, 405);
  } catch (_) {
    return respond({ error: '服务器繁忙，请稍后重试' }, 503);
  }
}
