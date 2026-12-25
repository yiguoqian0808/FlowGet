import assert from 'node:assert/strict';
import { DatabaseSync } from 'node:sqlite';
import { readFileSync } from 'node:fs';
import { handleControl } from '../cloud-sync/control.js';

const db = new DatabaseSync(':memory:');
db.exec(readFileSync(new URL('../cloud-sync/control.sql', import.meta.url), 'utf8'));
const env = {
  FLOWGET_ADMIN_TOKEN: 'example-admin-key-with-at-least-thirty-two-characters',
  DB: { prepare(sql) { return {
    bind(...args) { return {
      async first() { return db.prepare(sql).get(...args) ?? null; },
      async run() { return { meta: { changes: Number(db.prepare(sql).run(...args).changes) } }; }
    }; }
  }; } }
};
const url = 'https://example.test/v1/control?config=announcements';
const auth = { Authorization: 'Bearer ' + env.FLOWGET_ADMIN_TOKEN };
const call = (method, body, headers = auth, publicRead = false) => handleControl(new Request(url + (publicRead ? '&public=1' : ''), {
  method, headers: body ? { ...headers, 'Content-Type': 'application/json' } : headers,
  body: body ? JSON.stringify(body) : undefined
}), env);

assert.equal((await call('GET', undefined, {})).status, 401);
let response = await call('GET', undefined, {}, true);
assert.deepEqual((await response.json()).announcements, []);
const item = { id: '12345678-1234-4123-8123-123456789abc', title: '更新提示', body: '示例公告',
  versionCodes: [1005002, 1005003], frequency: 'once' };
response = await call('PUT', { revision: 0, announcements: [item] });
assert.equal(response.status, 200);
assert.equal((await response.json()).revision, 1);
assert.equal((await call('PUT', { revision: 0, announcements: [] })).status, 409);
response = await call('GET', undefined, {}, true);
assert.deepEqual((await response.json()).announcements[0].versionCodes, [1005002, 1005003]);
assert.equal((await call('PUT', { revision: 1, announcements: [{ ...item, frequency: 'invalid' }] })).status, 400);
response = await call('PUT', { revision: 1, announcements: [] });
assert.equal(response.status, 200);
response = await call('GET', undefined, {}, true);
assert.deepEqual((await response.json()).announcements, []);
console.log('Announcements: auth, publish, version targets, conflict, validation and withdrawal passed');
