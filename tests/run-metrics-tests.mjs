import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { DatabaseSync } from 'node:sqlite';
import { handleMetrics } from '../cloud-sync/metrics.js';

const database = new DatabaseSync(':memory:');
database.exec(readFileSync(new URL('../cloud-sync/schema.sql', import.meta.url), 'utf8'));
database.prepare('INSERT INTO account_sync (account_id, updated_at, payload) VALUES (?, ?, ?)')
  .run('fake-existing-user', 0, 'example-ciphertext');
database.exec(readFileSync(new URL('../cloud-sync/metrics.sql', import.meta.url), 'utf8'));

class Prepared {
  constructor(sql) { this.sql = sql; this.args = []; }
  bind(...args) { this.args = args; return this; }
  async first() { return database.prepare(this.sql).get(...this.args) ?? null; }
  async all() { return { results: database.prepare(this.sql).all(...this.args) }; }
  async run() {
    const result = database.prepare(this.sql).run(...this.args);
    return { meta: { changes: Number(result.changes) } };
  }
}

const env = {
  FLOWGET_ADMIN_TOKEN: 'example-admin-key-with-at-least-thirty-two-characters',
  DB: {
    prepare: sql => new Prepared(sql),
    batch: async statements => {
      database.exec('BEGIN');
      try {
        const results = [];
        for (const statement of statements) results.push(await statement.run());
        database.exec('COMMIT');
        return results;
      } catch (error) {
        database.exec('ROLLBACK');
        throw error;
      }
    }
  }
};

const endpoint = 'https://example.test/v1/metrics';
const auth = { Authorization: 'Bearer ' + env.FLOWGET_ADMIN_TOKEN };
const dashboard = async () => {
  const response = await handleMetrics(new Request(endpoint + '?days=30', { headers: auth }), env);
  assert.equal(response.status, 200);
  return response.json();
};
const submit = async payload => handleMetrics(new Request(endpoint, {
  method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(payload)
}), env);

assert.equal((await handleMetrics(new Request(endpoint), env)).status, 401);
assert.equal((await submit({ accountId: '', events: [] })).status, 400);
assert.equal((await submit({ accountId: 'fake-new-user', events: [{ id: 'bad', day: '2026-12-21' }] })).status, 400);

let data = await dashboard();
assert.equal(data.totalUsers, 1);
assert.equal(data.days.at(-1).newUsers, 0);

const event = { id: '12345678-1234-4123-8123-123456789abc', day: data.today };
assert.equal((await submit({ accountId: 'fake-new-user', events: [event] })).status, 200);
assert.equal((await submit({ accountId: 'fake-new-user', events: [event] })).status, 200);
assert.equal((await submit({ accountId: 'fake-existing-user', events: [] })).status, 200);

data = await dashboard();
assert.equal(data.totalUsers, 2);
assert.equal(data.days.at(-1).newUsers, 1);
assert.equal(data.days.at(-1).activeUsers, 2);
assert.equal(data.days.at(-1).parses, 1);
assert.equal(data.days.at(-1).totalUsers, 2);
// 旧版客户端只会写云同步表，统计上线后出现的历史账号也应进入累计并集。
database.prepare('INSERT INTO account_sync (account_id, updated_at, payload) VALUES (?, ?, ?)')
  .run('fake-late-legacy-user', 0, 'example-ciphertext');
data = await dashboard();
assert.equal(data.totalUsers, 3);
assert.equal(data.days.at(-1).newUsers, 1);
assert.equal(data.days.at(-1).totalUsers, 3);
console.log('Metrics: baseline, daily new, active dedup, parse dedup and auth passed');
