/**
 * FlowGet Cloudflare Workers + D1 轻量跨设备同步服务端
 * - 按华为账号 unionId 隔离数据，无需用户开通华为云空间会员。
 * - Cookie 为端侧 AES-256-GCM 密文，服务端不持有明文。
 */

import { handleControl } from './control.js';
import { handleMetrics } from './metrics.js';

function jsonResponse(body, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: {
      'Content-Type': 'application/json; charset=utf-8',
      'Access-Control-Allow-Origin': '*',
      'Access-Control-Allow-Methods': 'GET, POST, OPTIONS',
      'Access-Control-Allow-Headers': 'Content-Type, X-FG-Key'
    }
  });
}

export default {
  async fetch(request, env) {
    if (request.method === 'OPTIONS') {
      return jsonResponse({ ok: true });
    }

    const url = new URL(request.url);
    if (url.pathname === '/v1/control') return handleControl(request, env);
    if (url.pathname === '/v1/metrics') return handleMetrics(request, env);
    if (request.method === 'GET' && url.pathname === '/health') {
      return jsonResponse({ ok: true, service: 'flowget-cloud-sync' });
    }

    if (request.method !== 'POST' || url.pathname !== '/v1/sync') {
      return jsonResponse({ ok: false, error: 'Not Found' }, 404);
    }

    if (env.SYNC_API_KEY) {
      const key = request.headers.get('X-FG-Key') || '';
      if (key !== env.SYNC_API_KEY) {
        return jsonResponse({ ok: false, error: 'Unauthorized' }, 401);
      }
    }

    let body;
    try {
      body = await request.json();
    } catch (_) {
      return jsonResponse({ ok: false, error: 'Invalid JSON' }, 400);
    }

    const accountId = typeof body?.accountId === 'string' ? body.accountId.trim() : '';
    if (!accountId || accountId.length > 128) {
      return jsonResponse({ ok: false, error: 'Invalid accountId' }, 400);
    }

    const now = Date.now();
    const entries = Array.isArray(body.entries) ? body.entries.slice(0, 2000) : [];
    const statements = [];

    for (const item of entries) {
      if (!item || typeof item.id !== 'string' || !item.id || typeof item.relativePath !== 'string' || !item.relativePath) {
        continue;
      }
      const id = item.id.slice(0, 256);
      const batchId = typeof item.batchId === 'string' ? item.batchId.slice(0, 128) : '';
      const provider = typeof item.provider === 'string' ? item.provider.slice(0, 64) : 'direct';
      const relativePath = item.relativePath.slice(0, 1024);
      const size = Number.isSafeInteger(item.size) ? item.size : -1;
      const status = typeof item.status === 'string' ? item.status.slice(0, 32) : 'completed';
      const finishedAt = Number.isSafeInteger(item.finishedAt) ? item.finishedAt : 0;

      statements.push(
        env.DB.prepare(
          `INSERT INTO download_history
             (account_id, id, batch_id, provider, relative_path, size, status, finished_at, updated_at)
           VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
           ON CONFLICT(account_id, id) DO UPDATE SET
             batch_id = excluded.batch_id,
             provider = excluded.provider,
             relative_path = excluded.relative_path,
             size = excluded.size,
             status = excluded.status,
             finished_at = excluded.finished_at,
             updated_at = excluded.updated_at
           WHERE excluded.finished_at >= download_history.finished_at`
        ).bind(accountId, id, batchId, provider, relativePath, size, status, finishedAt, now)
      );
    }

    const cookies = body.cookies;
    if (cookies && typeof cookies.payload === 'string' && cookies.payload.length > 0 && cookies.payload.length <= 65536) {
      const cUpdatedAt = Number.isSafeInteger(cookies.updatedAt) ? cookies.updatedAt : now;
      statements.push(
        env.DB.prepare(
          `INSERT INTO account_sync (account_id, updated_at, payload)
           VALUES (?, ?, ?)
           ON CONFLICT(account_id) DO UPDATE SET
             updated_at = excluded.updated_at,
             payload = excluded.payload
           WHERE excluded.updated_at >= account_sync.updated_at`
        ).bind(accountId, cUpdatedAt, cookies.payload)
      );
    }

    // D1 batch 分块执行
    for (let i = 0; i < statements.length; i += 80) {
      await env.DB.batch(statements.slice(i, i + 80));
    }

    const historyRes = await env.DB.prepare(
      `SELECT id, batch_id AS batchId, provider, relative_path AS relativePath, size, status, finished_at AS finishedAt
       FROM download_history
       WHERE account_id = ?
       ORDER BY finished_at DESC
       LIMIT 2000`
    ).bind(accountId).all();

    const cookieRow = await env.DB.prepare(
      `SELECT updated_at AS updatedAt, payload
       FROM account_sync
       WHERE account_id = ?
       LIMIT 1`
    ).bind(accountId).first();

    return jsonResponse({
      ok: true,
      uploaded: entries.length,
      entries: Array.isArray(historyRes?.results) ? historyRes.results : [],
      cookies: cookieRow || null
    });
  }
};
