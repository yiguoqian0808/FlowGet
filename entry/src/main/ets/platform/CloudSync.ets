import { cloudCommon, cloudDatabase } from '@kit.CloudFoundationKit';
import { common } from '@kit.AbilityKit';
import { buffer } from '@kit.ArkTS';
import { BusinessError } from '@kit.BasicServicesKit';
import auth from '@hw-agconnect/auth';
import { HistoryEntry } from '../core/Models';
import {
  exportAccountSnapshot,
  applyAccountSnapshot,
  encryptAccountSnapshot,
  decryptAccountSnapshot,
  getAccountsUpdatedAt
} from './AccountStore';

export const CLOUD_ZONE_NAME = 'FlowGet';

export class DownloadHistory extends cloudDatabase.DatabaseObject {
  public id: string | undefined;
  public accountId: string | undefined;
  public batchId: string | undefined;
  public provider: string | undefined;
  public relativePath: string | undefined;
  public size: number | undefined;
  public status: string | undefined;
  public finishedAt: number | undefined;
  public updatedAt: number | undefined;

  public naturalbase_ClassName(): string {
    return 'DownloadHistory';
  }
}

export class AccountSync extends cloudDatabase.DatabaseObject {
  public accountId: string | undefined;
  public updatedAt: number | undefined;
  public payload: string | undefined;

  public naturalbase_ClassName(): string {
    return 'AccountSync';
  }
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

let cloudConfigured: boolean = false;
let cloudStatusHint: string = '等待 AGC 云数据库初始化';

export function isCloudConfigured(): boolean {
  return cloudConfigured;
}

export function getCloudStatusHint(): string {
  return cloudStatusHint;
}

export function initCloudEnvironment(context: common.UIAbilityContext): boolean {
  if (cloudConfigured) return true;
  try {
    const rawBytes: Uint8Array = context.resourceManager.getRawFileContentSync('agconnect-services.json');
    const jsonString: string = buffer.from(rawBytes).toString('utf8');
    if (!jsonString || jsonString.trim().length < 20) {
      cloudConfigured = false;
      cloudStatusHint = 'agconnect-services.json 为空，请在 AGC 重新下载';
      return false;
    }
    auth.init(context, jsonString);
    cloudCommon.init({
      region: cloudCommon.CloudRegion.CHINA,
      authProvider: auth.getAuthProvider(),
      databaseOptions: {
        schema: 'schema.json'
      }
    });
    cloudConfigured = true;
    cloudStatusHint = '华为 AGC 云数据库已就绪';
    return true;
  } catch (_) {
    cloudConfigured = false;
    cloudStatusHint = '未检测到 agconnect-services.json（请放到 entry/src/main/resources/rawfile/）';
    return false;
  }
}

export async function signInCloudAuth(): Promise<string> {
  if (!cloudConfigured) return '';
  try {
    const existing = await auth.getCurrentUser();
    if (existing) {
      const uid = existing.getUid();
      if (uid) return uid;
    }
  } catch (_) {}
  const result = await auth.signIn({
    autoCreateUser: true,
    credentialInfo: {
      kind: 'hwid'
    }
  });
  return result.getUser().getUid() || '';
}

export async function signOutCloudAuth(): Promise<void> {
  if (!cloudConfigured) return;
  try {
    await auth.signOut();
  } catch (_) {}
}

function toCloudHistory(entry: HistoryEntry, unionId: string, now: number): DownloadHistory {
  const row = new DownloadHistory();
  row.id = entry.id;
  row.accountId = unionId;
  row.batchId = entry.batchId || '';
  row.provider = entry.provider || 'direct';
  row.relativePath = entry.relativePath || '';
  row.size = entry.size;
  row.status = entry.status || 'completed';
  row.finishedAt = entry.finishedAt;
  row.updatedAt = now;
  return row;
}

function fromCloudHistory(row: DownloadHistory, unionId: string): HistoryEntry | undefined {
  if (!row.id || !row.relativePath) return undefined;
  const entry = new HistoryEntry();
  entry.id = row.id;
  entry.batchId = row.batchId || '';
  entry.provider = row.provider || 'direct';
  entry.relativePath = row.relativePath;
  entry.size = typeof row.size === 'number' ? row.size : -1;
  entry.status = row.status || 'completed';
  entry.accountId = row.accountId || unionId;
  entry.finishedAt = typeof row.finishedAt === 'number' ? row.finishedAt : 0;
  return entry;
}

/** 双向同步 AES-256-GCM 加密后的平台 Cookie 至 AGC 云数据库 AccountSync 表。 */
export async function syncCookiesWithCloudDB(unionId: string): Promise<number> {
  if (!unionId || !cloudConfigured) return 0;
  try {
    await signInCloudAuth();
    const zone = cloudDatabase.zone(CLOUD_ZONE_NAME);
    const query = new cloudDatabase.DatabaseQuery(AccountSync);
    query.equalTo('accountId', unionId);
    const rows: AccountSync[] = await zone.query(query);
    const remoteRow = rows.length > 0 ? rows[0] : undefined;
    const remoteTs = remoteRow && typeof remoteRow.updatedAt === 'number' ? remoteRow.updatedAt : 0;
    const localSnap = exportAccountSnapshot();
    const localTs = getAccountsUpdatedAt();
    const hasLocalCookies = Object.keys(localSnap.cookies).length > 0;

    let applied = 0;
    if (remoteRow && remoteRow.payload && (remoteTs >= localTs || !hasLocalCookies)) {
      const remoteSnap = await decryptAccountSnapshot(unionId, remoteRow.payload);
      if (remoteSnap && remoteSnap.cookies) {
        applied = await applyAccountSnapshot(remoteSnap);
      }
    }

    const latestSnap = exportAccountSnapshot();
    const latestHasCookies = Object.keys(latestSnap.cookies).length > 0;
    if (latestHasCookies && (!remoteRow || localTs > remoteTs)) {
      latestSnap.updatedAt = localTs > 0 ? localTs : Date.now();
      const enc = await encryptAccountSnapshot(unionId, latestSnap);
      const record = new AccountSync();
      record.accountId = unionId;
      record.updatedAt = latestSnap.updatedAt;
      record.payload = enc;
      await zone.upsert(record);
    }
    return applied;
  } catch (_) {
    return 0;
  }
}

export async function syncHistoryWithCloudDB(unionId: string, localEntries: HistoryEntry[]): Promise<CloudSyncResult> {
  const out = new CloudSyncResult();
  out.merged = localEntries.slice();
  if (!unionId) {
    out.hint = '请先登录华为账号';
    return out;
  }
  if (!cloudConfigured) {
    out.hint = cloudStatusHint;
    return out;
  }

  try {
    await signInCloudAuth();
    const zone = cloudDatabase.zone(CLOUD_ZONE_NAME);
    const query = new cloudDatabase.DatabaseQuery(DownloadHistory);
    query.equalTo('accountId', unionId);
    const remoteRows: DownloadHistory[] = await zone.query(query);

    const mergedMap = new Map<string, HistoryEntry>();
    for (const item of localEntries) {
      if (!item || !item.id || !item.relativePath) continue;
      item.accountId = unionId;
      mergedMap.set(item.id, item);
    }

    const remoteTimeMap = new Map<string, number>();
    const fromCloud: HistoryEntry[] = [];
    for (const row of remoteRows) {
      const converted = fromCloudHistory(row, unionId);
      if (!converted) continue;
      remoteTimeMap.set(converted.id, converted.finishedAt);
      const local = mergedMap.get(converted.id);
      if (!local || converted.finishedAt > local.finishedAt) {
        mergedMap.set(converted.id, converted);
        fromCloud.push(converted);
      }
    }

    const allMerged: HistoryEntry[] = [];
    mergedMap.forEach((v: HistoryEntry) => { allMerged.push(v); });
    allMerged.sort((a: HistoryEntry, b: HistoryEntry) => b.finishedAt - a.finishedAt);

    const bounded = allMerged.slice(0, 2000);
    const now = Date.now();
    const toUpload: DownloadHistory[] = [];
    for (const item of bounded) {
      const remoteFinished = remoteTimeMap.get(item.id);
      if (remoteFinished === undefined || item.finishedAt > remoteFinished) {
        toUpload.push(toCloudHistory(item, unionId, now));
      }
    }

    const chunkSize = 100;
    let uploadedCount = 0;
    for (let i = 0; i < toUpload.length; i += chunkSize) {
      const chunk = toUpload.slice(i, i + chunkSize);
      const affected = await zone.upsert(chunk);
      uploadedCount += affected;
    }

    out.cookiesSynced = await syncCookiesWithCloudDB(unionId);
    out.merged = allMerged;
    out.newFromCloud = fromCloud;
    out.cloudSynced = true;
    out.uploaded = uploadedCount;
    out.downloaded = fromCloud.length;
    out.hint = '华为 AGC 云数据库已同步';
    cloudStatusHint = '华为 AGC 云数据库已连接';
    return out;
  } catch (e) {
    const err = e as BusinessError;
    const codeText = err && typeof err.code === 'number' ? '（错误码 ' + err.code.toString() + '）' : '';
    out.cloudSynced = false;
    out.hint = 'AGC 云数据库同步未完成' + codeText + '，请确认已在 AGC 开通认证服务与 FlowGet 存储区';
    return out;
  }
}
