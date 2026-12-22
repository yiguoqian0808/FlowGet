import { http } from '@kit.NetworkKit';
import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import { featureDisabled } from './RemoteFeatures';

const URL = 'https://flowget.xn--6or.gay/v1/metrics';
const PREF_NAME = 'flowget_metrics';
const PENDING_KEY = 'pending_parses';
const CHINA_OFFSET_MS = 8 * 60 * 60 * 1000;

class PendingParse {
  id: string = '';
  day: string = '';
}

class StoredParses {
  accountId: string = '';
  events: PendingParse[] = [];
}

let pref: preferences.Preferences | undefined = undefined;
let accountId: string = '';
let pending: PendingParse[] = [];
let sending: boolean = false;
let saveTask: Promise<void> = Promise.resolve();

function chinaDay(): string {
  return new Date(Date.now() + CHINA_OFFSET_MS).toISOString().slice(0, 10);
}

function savePending(): Promise<void> {
  if (!pref) return Promise.resolve();
  const snapshot = new StoredParses();
  snapshot.accountId = accountId;
  snapshot.events = pending.slice();
  const text = JSON.stringify(snapshot);
  saveTask = saveTask.catch(() => {}).then(async (): Promise<void> => {
    if (!pref) return;
    await pref.put(PENDING_KEY, text);
    await pref.flush();
  });
  return saveTask;
}

function useAccount(value: string): void {
  if (accountId === value) return;
  accountId = value;
  pending = [];
  savePending().catch(() => {});
}

export async function initMetricsReporter(context: common.UIAbilityContext, signedInId: string): Promise<void> {
  try {
    pref = await preferences.getPreferences(context, PREF_NAME);
    const saved = await pref.get(PENDING_KEY, '');
    if (typeof saved === 'string' && saved) {
      const value = JSON.parse(saved) as StoredParses;
      if (value && value.accountId === signedInId && Array.isArray(value.events)) {
        accountId = signedInId;
        pending = value.events.filter((item: PendingParse): boolean =>
          !!item && typeof item.id === 'string' && typeof item.day === 'string').slice(-100);
      }
    }
  } catch (_) { /* 统计不可用不影响解析。 */ }
  useAccount(signedInId);
}

async function postMetrics(uid: string, events: PendingParse[]): Promise<void> {
  const client = http.createHttp();
  try {
    const body = JSON.stringify({ accountId: uid, events });
    const response = await client.request(URL, {
      method: http.RequestMethod.POST,
      header: { 'Content-Type': 'application/json' },
      extraData: body,
      expectDataType: http.HttpDataType.STRING,
      connectTimeout: 4000,
      readTimeout: 6000,
      maxLimit: 1024,
      usingCache: false
    });
    if (response.responseCode !== 200) throw new Error('统计服务不可用');
  } finally {
    client.destroy();
  }
}

async function flush(uid: string): Promise<void> {
  if (sending || !uid || featureDisabled('cloud-sync')) return;
  sending = true;
  try {
    const oldest = Date.parse(chinaDay() + 'T00:00:00Z') - 89 * 86400000;
    pending = pending.filter((item: PendingParse): boolean =>
      Date.parse(item.day + 'T00:00:00Z') >= oldest);
    await savePending();
    let first = true;
    while (first || pending.length > 0) {
      first = false;
      if (accountId !== uid) return;
      const batch = pending.slice(0, 25);
      await postMetrics(uid, batch);
      if (accountId !== uid) return;
      const sent = batch.map((item: PendingParse): string => item.id);
      pending = pending.filter((item: PendingParse): boolean => !sent.includes(item.id));
      await savePending();
    }
  } catch (_) { /* 离线时保留待上报的解析事件。 */ }
  finally {
    sending = false;
    if (accountId && accountId !== uid) flush(accountId).catch(() => {});
  }
}

export function reportActiveUser(uid: string): void {
  if (!uid || featureDisabled('cloud-sync')) return;
  useAccount(uid);
  flush(uid).catch(() => {});
}

export function reportSuccessfulParse(uid: string): void {
  if (!uid || featureDisabled('cloud-sync')) return;
  useAccount(uid);
  const item = new PendingParse();
  item.id = util.generateRandomUUID();
  item.day = chinaDay();
  pending.push(item);
  if (pending.length > 100) pending = pending.slice(-100);
  savePending().catch(() => {});
  flush(uid).catch(() => {});
}

export function stopMetricsReporter(): void {
  useAccount('');
}
