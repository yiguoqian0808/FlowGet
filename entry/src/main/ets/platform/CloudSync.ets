import { http } from '@kit.NetworkKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { appLog } from './AppLog';
import { featureDisabled } from './RemoteFeatures';
import { Issue } from '../core/ErrorJournal';
import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { HistoryEntry } from '../core/Models';
import {
  exportAccountSnapshot,
  applyAccountSnapshot,
  encryptAccountSnapshot,
  decryptAccountSnapshot,
  getAccountsUpdatedAt
} from './AccountStore';

/**
 * 部署 cloud-sync/worker.js 到 Cloudflare Workers 后，将你的 Worker HTTPS 地址填到此处：
 * 例如：'https://flowget-cloud-sync.yourname.workers.dev'
 */
export const DEFAULT_CLOUD_SYNC_ENDPOINT = 'https://flowget.xn--6or.gay';
const PREF_NAME = 'flowget_cloud_sync';
const KEY_ENDPOINT = 'worker_endpoint';

class SyncCookiePayload {
  updatedAt: number = 0;
  payload: string = '';
}

class SyncRequestBody {
  accountId: string = '';
  entries: HistoryEntry[] = [];
  cookies: SyncCookiePayload | undefined = undefined;
}

class RemoteHistoryItem {
  id: string = '';
  batchId: string = '';
  provider: string = 'direct';
  relativePath: string = '';
  size: number = -1;
  status: string = 'completed';
  finishedAt: number = 0;
}

class SyncResponseBody {
  ok: boolean = false;
  uploaded: number = 0;
  entries: RemoteHistoryItem[] = [];
  cookies: SyncCookiePayload | null = null;
  error: string = '';
}

export class CloudSyncResult {
  merged: HistoryEntry[] = [];
  newFromCloud: HistoryEntry[] = [];
  cloudSynced: boolean = false;
  uploaded: number = 0;
  downloaded: number = 0;
  cookiesSynced: number = 0;
  hint: string = '';
}

let syncPref: preferences.Preferences | undefined = undefined;
let activeEndpoint: string = DEFAULT_CLOUD_SYNC_ENDPOINT;
let cloudStatusHint: string = DEFAULT_CLOUD_SYNC_ENDPOINT
  ? 'Cloudflare 云同步已就绪'
  : '云同步服务端点待配置（当前仅本机保存，请部署 cloud-sync/worker.js 后填写地址）';

function normalizeEndpoint(raw: string): string {
  const trimmed = raw.trim().replace(/\/+$/, '');
  if (!/^https:\/\/[A-Za-z0-9.-]+(?::\d+)?(?:\/[^\s]*)?$/i.test(trimmed)) return '';
  return trimmed;
}

export async function initCloudSync(context: common.UIAbilityContext): Promise<void> {
  if (!syncPref) {
    syncPref = await preferences.getPreferences(context, PREF_NAME);
  }
  const saved = await syncPref.get(KEY_ENDPOINT, '');
  const savedNorm = typeof saved === 'string' ? normalizeEndpoint(saved) : '';
  const defNorm = normalizeEndpoint(DEFAULT_CLOUD_SYNC_ENDPOINT);
  activeEndpoint = savedNorm || defNorm;
  cloudStatusHint = activeEndpoint
    ? 'Cloudflare 云同步已就绪'
    : '云同步服务端点待配置（当前仅本机保存，部署 cloud-sync 后填入地址即可跨设备同步）';
}

export function isCloudConfigured(): boolean {
  return activeEndpoint.length > 0;
}

export function getCloudSyncEndpoint(): string {
  return activeEndpoint;
}

export function getCloudStatusHint(): string {
  return cloudStatusHint;
}

export async function setCloudSyncEndpoint(rawUrl: string): Promise<boolean> {
  const norm = normalizeEndpoint(rawUrl);
  if (rawUrl.trim() && !norm) {
    throw new Error('请输入有效的 HTTPS Worker 地址（如 https://xxx.workers.dev）');
  }
  activeEndpoint = norm || normalizeEndpoint(DEFAULT_CLOUD_SYNC_ENDPOINT);
  if (syncPref) {
    if (norm) {
      await syncPref.put(KEY_ENDPOINT, norm);
    } else {
      await syncPref.delete(KEY_ENDPOINT);
    }
    await syncPref.flush();
  }
  cloudStatusHint = activeEndpoint
    ? 'Cloudflare 云同步已就绪'
    : '云同步服务端点待配置（当前仅本机保存）';
  return isCloudConfigured();
}

const CLOUD_DOH_FALLBACKS: string[] = [
  'https://223.5.5.5/dns-query',
  'https://1.12.12.12/dns-query'
];

function extractNetErr(err: Object): string {
  if (err instanceof Error && err.message) return err.message;
  const be = err as BusinessError;
  const code = typeof be.code === 'number' ? be.code.toString() : '';
  const msg = typeof be.message === 'string' ? be.message : '';
  if (code && msg) return code + ': ' + msg;
  if (msg) return msg;
  if (code) return 'err ' + code;
  return String(err);
}

async function postSyncOnce(payloadJson: string, dohUrl: string): Promise<SyncResponseBody> {
  const client = http.createHttp();
  try {
    const headers: Record<string, string> = { 'Content-Type': 'application/json' };
    const options: http.HttpRequestOptions = {
      method: http.RequestMethod.POST,
      header: headers,
      extraData: payloadJson,
      expectDataType: http.HttpDataType.STRING,
      connectTimeout: 8000,
      readTimeout: 15000,
      maxLimit: 8388608,
      usingCache: false
    };
    if (dohUrl) {
      options.dnsOverHttps = dohUrl;
    }
    const resp = await client.request(activeEndpoint + '/v1/sync', options);
    if (resp.responseCode < 200 || resp.responseCode >= 300 || typeof resp.result !== 'string') {
      throw new Error('HTTP ' + resp.responseCode.toString());
    }
    const parsed = JSON.parse(resp.result) as SyncResponseBody;
    if (!parsed || parsed.ok !== true) {
      throw new Error(parsed?.error || '服务端同步异常');
    }
    return parsed;
  } finally {
    client.destroy();
  }
}

async function postSync(body: SyncRequestBody): Promise<SyncResponseBody> {
  const payloadJson = JSON.stringify(body);
  try {
    return await postSyncOnce(payloadJson, '');
  } catch (err) {
    const msg = extractNetErr(err as Object);
    const isDnsErr = /resolve|dns|2300006/i.test(msg);
    if (!isDnsErr) {
      throw new Error(msg);
    }
    let lastMsg = msg;
    for (const doh of CLOUD_DOH_FALLBACKS) {
      try {
        return await postSyncOnce(payloadJson, doh);
      } catch (e2) {
        lastMsg = extractNetErr(e2 as Object);
      }
    }
    throw new Error(lastMsg);
  }
}

export async function syncCookiesWithCloud(unionId: string): Promise<number> {
  if (featureDisabled('cloud-sync')) return 0;
  if (!unionId || !activeEndpoint) return 0;
  try {
    const localSnap = exportAccountSnapshot();
    const localTs = getAccountsUpdatedAt();
    const hasLocal = Object.keys(localSnap.cookies).length > 0;

    const req = new SyncRequestBody();
    req.accountId = unionId;
    req.entries = [];
    if (hasLocal) {
      localSnap.updatedAt = localTs > 0 ? localTs : Date.now();
      const cookieBody = new SyncCookiePayload();
      cookieBody.updatedAt = localSnap.updatedAt;
      cookieBody.payload = await encryptAccountSnapshot(unionId, localSnap);
      req.cookies = cookieBody;
    }

    const reply = await postSync(req);
    let applied = 0;
    if (reply.cookies && reply.cookies.payload && (reply.cookies.updatedAt >= localTs || !hasLocal)) {
      const dec = await decryptAccountSnapshot(unionId, reply.cookies.payload);
      if (dec && dec.cookies) {
        applied = await applyAccountSnapshot(dec);
      }
    }
    cloudStatusHint = 'Cloudflare 云同步已连接';
    return applied;
  } catch (e) {
    appLog.report(Issue.Sync, e as Object);
    return 0;
  }
}

export async function syncHistoryWithCloud(unionId: string, localEntries: HistoryEntry[]): Promise<CloudSyncResult> {
  const out = new CloudSyncResult();
  out.merged = localEntries.slice();
  if (featureDisabled('cloud-sync')) {
    out.hint = '云同步暂不可用，已保留本机数据';
    return out;
  }
  if (!unionId) {
    out.hint = '请先登录华为账号';
    return out;
  }
  if (!activeEndpoint) {
    out.hint = cloudStatusHint;
    return out;
  }

  try {
    const localSnap = exportAccountSnapshot();
    const localTs = getAccountsUpdatedAt();
    const hasLocalCookies = Object.keys(localSnap.cookies).length > 0;

    const req = new SyncRequestBody();
    req.accountId = unionId;
    req.entries = localEntries.slice(0, 2000);
    if (hasLocalCookies) {
      localSnap.updatedAt = localTs > 0 ? localTs : Date.now();
      const cookieBody = new SyncCookiePayload();
      cookieBody.updatedAt = localSnap.updatedAt;
      cookieBody.payload = await encryptAccountSnapshot(unionId, localSnap);
      req.cookies = cookieBody;
    }

    const reply = await postSync(req);

    const mergedMap = new Map<string, HistoryEntry>();
    for (const item of localEntries) {
      if (!item || !item.id || !item.relativePath) continue;
      item.accountId = unionId;
      mergedMap.set(item.id, item);
    }

    const fromCloud: HistoryEntry[] = [];
    if (Array.isArray(reply.entries)) {
      for (const r of reply.entries) {
        if (!r || !r.id || !r.relativePath) continue;
        const entry = new HistoryEntry();
        entry.id = r.id;
        entry.batchId = r.batchId || '';
        entry.provider = r.provider || 'direct';
        entry.relativePath = r.relativePath;
        entry.size = typeof r.size === 'number' ? r.size : -1;
        entry.status = r.status || 'completed';
        entry.accountId = unionId;
        entry.finishedAt = typeof r.finishedAt === 'number' ? r.finishedAt : 0;

        const existing = mergedMap.get(entry.id);
        if (!existing || entry.finishedAt > existing.finishedAt) {
          mergedMap.set(entry.id, entry);
          fromCloud.push(entry);
        }
      }
    }

    const allMerged: HistoryEntry[] = [];
    mergedMap.forEach((v: HistoryEntry) => { allMerged.push(v); });
    allMerged.sort((a: HistoryEntry, b: HistoryEntry) => b.finishedAt - a.finishedAt);

    if (reply.cookies && reply.cookies.payload && (reply.cookies.updatedAt >= localTs || !hasLocalCookies)) {
      const dec = await decryptAccountSnapshot(unionId, reply.cookies.payload);
      if (dec && dec.cookies) {
        out.cookiesSynced = await applyAccountSnapshot(dec);
      }
    }

    out.merged = allMerged;
    out.newFromCloud = fromCloud;
    out.cloudSynced = true;
    out.uploaded = reply.uploaded;
    out.downloaded = fromCloud.length;
    out.hint = 'Cloudflare 云数据库已同步';
    cloudStatusHint = 'Cloudflare 云同步已连接';
    return out;
  } catch (e) {
    appLog.report(Issue.Sync, e as Object);
    out.cloudSynced = false;
    out.hint = '云同步请求失败（' + (extractNetErr(e as Object) || '网络异常') + '），已保留本机数据';
    return out;
  }
}
