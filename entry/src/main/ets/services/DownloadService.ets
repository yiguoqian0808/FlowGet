import { releaseQuark } from '../platform/QuarkResolver';
import { releaseBaidu } from '../platform/BaiduResolver';
import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { DownloadTask, HistoryEntry, TaskState, TransferSpec, isLive } from '../core/Models';
import { nextTasks } from '../core/Scheduler';
import { planRecovery, RecoveryPlan } from '../core/Recovery';
import { TaskStore } from '../platform/TaskStore';
import { LocalStorage } from '../platform/LocalStorage';
import { AgentEngine } from '../platform/AgentEngine';
import { LiveProgress } from '../platform/LiveProgress';
import { getHuaweiAccount, markHuaweiSynced } from '../platform/HuaweiAccount';
import {
  exportAccountSnapshot,
  applyAccountSnapshot,
  encryptAccountSnapshot,
  decryptAccountSnapshot,
  getAccountsUpdatedAt
} from '../platform/AccountStore';
import { util } from '@kit.ArkTS';

const SYNC_FILE = 'flowget-history-sync.json';
const SETTINGS_PREF = 'flowget_settings';

export class HistorySyncReport {
  total: number = 0;
  cloudSynced: boolean = false;
  uploaded: number = 0;
  downloaded: number = 0;
  hint: string = '';
}

class SpeedSample {
  bytes: number = 0;
  at: number = 0;
  constructor(bytes: number, at: number) {
    this.bytes = bytes;
    this.at = at;
  }
}

class SyncPayload {
  accountId: string = '';
  updatedAt: number = 0;
  entries: HistoryEntry[] = [];
}

export class DownloadService {
  private store = new TaskStore();
  private files: LocalStorage;
  private engine: AgentEngine;
  private live: LiveProgress;
  private settingsPref: preferences.Preferences | undefined = undefined;
  private maxConcurrency: number = 3;
  private speedSamples: Map<string, SpeedSample> = new Map<string, SpeedSample>();
  private tasks: DownloadTask[] = [];
  private historyRows: HistoryEntry[] = [];
  private locked: boolean = false;
  private initialized: boolean = false;

  constructor(context: common.UIAbilityContext) {
    this.files = new LocalStorage(context);
    this.engine = new AgentEngine(context);
    this.live = new LiveProgress(context);
  }

  async initialize(context: common.UIAbilityContext): Promise<void> {
    if (this.initialized) return;
    await this.files.initSystemDownloads();
    await this.live.initialize();
    try {
      this.settingsPref = await preferences.getPreferences(context, SETTINGS_PREF);
      const savedConc = await this.settingsPref.get('max_concurrency', 3);
      if (typeof savedConc === 'number' && Number.isSafeInteger(savedConc) && savedConc >= 1 && savedConc <= 512) {
        this.maxConcurrency = savedConc;
      }
    } catch (_) {}
    await this.store.open(context);
    this.tasks = await this.store.load();
    for (const t of this.tasks) { t.speedBps = 0; }
    this.historyRows = await this.store.loadHistory();
    // 创建系统任务之前已落库；未知状态禁止自动重建或覆盖文件。
    for (const t of this.tasks) {
      if (!t.engineId && isLive(t.status)) {
        t.status = TaskState.Unknown;
        t.error = '上次创建任务中断，请核查后再操作';
        await this.store.save(t);
      }
    }
    this.initialized = true;
  }

  isSystemStorage(): boolean {
    return this.files.isSystemDownloadDir();
  }

  storageLabel(): string {
    return this.files.displayRoot();
  }

  async authorizeSystemDownloads(): Promise<boolean> {
    return await this.files.requestSystemDownloads();
  }

  liveProgressEnabled(): boolean {
    return this.live.isEnabled();
  }

  liveProgressStatus(): string {
    return this.live.statusText();
  }

  async setLiveProgressEnabled(on: boolean): Promise<void> {
    await this.live.setEnabled(on);
    if (on) {
      await this.live.sync(this.tasks, this.totalSpeedBps());
    }
  }

  async testCompletionNotification(): Promise<string> {
    return await this.live.sendTestNotification();
  }

  async openNotificationSettings(): Promise<string> {
    return await this.live.openSystemNotificationSettings();
  }

  async refreshNotificationState(): Promise<void> {
    await this.live.refreshPermissionState();
  }

  getMaxConcurrency(): number {
    return this.maxConcurrency;
  }

  async setMaxConcurrency(limit: number): Promise<void> {
    const clamped = Math.max(1, Math.min(512, Math.floor(limit)));
    this.maxConcurrency = clamped;
    if (this.settingsPref) {
      try {
        await this.settingsPref.put('max_concurrency', clamped);
        await this.settingsPref.flush();
      } catch (_) {}
    }
  }

  totalSpeedBps(): number {
    let sum = 0;
    for (const t of this.tasks) {
      if (t.status === TaskState.Running && t.speedBps > 0) sum += t.speedBps;
    }
    return sum;
  }

  list(): DownloadTask[] {
    return this.tasks.map((t: DownloadTask) => {
      const copy = JSON.parse(JSON.stringify(t)) as DownloadTask;
      copy.sourceUrl = '';
      copy.fileId = '';
      return copy;
    });
  }

  history(): HistoryEntry[] {
    return this.historyRows.slice();
  }

  private async recordHistory(t: DownloadTask, status: string, size: number): Promise<void> {
    const entry = new HistoryEntry();
    entry.id = t.id;
    entry.batchId = t.batchId;
    entry.provider = t.provider;
    entry.relativePath = t.relativePath;
    entry.size = size;
    entry.status = status;
    entry.accountId = getHuaweiAccount().unionId;
    entry.finishedAt = Date.now();
    await this.store.saveHistory(entry);
    const idx = this.historyRows.findIndex((h: HistoryEntry) => h.id === entry.id);
    if (idx >= 0) this.historyRows[idx] = entry;
    else this.historyRows.unshift(entry);
  }

  private async save(t: DownloadTask): Promise<void> {
    t.updatedAt = Date.now();
    await this.store.save(t);
  }

  private acquire(): void {
    if (!this.initialized || this.locked) throw new Error('任务中心忙，请稍后再试');
    this.locked = true;
  }

  async preview(specs: TransferSpec[]): Promise<RecoveryPlan> {
    this.acquire();
    try { return await planRecovery(specs, this.tasks, this.files); }
    finally { this.locked = false; }
  }

  async enqueue(specs: TransferSpec[]): Promise<RecoveryPlan> {
    this.acquire();
    try {
      const plan = await planRecovery(specs, this.tasks, this.files);
      if (plan.conflicts.length > 0) throw new Error('存在同名或大小不符的文件，请修改目标名称；不会覆盖原文件');
      const batch = util.generateRandomUUID();
      const added: DownloadTask[] = [];
      for (const spec of plan.candidates) {
        const t = new DownloadTask();
        t.id = util.generateRandomUUID();
        t.batchId = batch;
        t.provider = spec.provider;
        t.fileId = spec.fileId;
        t.sourceUrl = spec.url;
        t.relativePath = spec.path;
        t.expectedBytes = spec.size;
        t.total = spec.size;
        t.createdAt = Date.now();
        t.updatedAt = t.createdAt;
        added.push(t);
      }
      await this.store.addBatch(added);
      for (const task of added) this.tasks.push(task);
      return plan;
    } finally { this.locked = false; }
  }

  async tick(): Promise<void> {
    if (!this.initialized || this.locked) return;
    this.locked = true;
    try {
      for (const t of this.tasks) {
        if (!t.engineId) continue;
        if (t.status === TaskState.Completed || t.status === TaskState.Failed) continue;
        try {
          const p = await this.engine.inspect(t.engineId);
          const before = t.status;
          const oldReceived = t.received;
          const oldTotal = t.total;
          const now = Date.now();
          t.received = p.received;
          t.total = p.total >= 0 ? p.total : t.expectedBytes;
          t.status = p.status;
          t.error = p.error;
          if (p.status === TaskState.Running) {
            const prev = this.speedSamples.get(t.id);
            if (prev && now > prev.at) {
              const dt = (now - prev.at) / 1000;
              const delta = Math.max(0, t.received - prev.bytes);
              const instant = Math.floor(delta / dt);
              t.speedBps = t.speedBps > 0 ? Math.floor(t.speedBps * 0.4 + instant * 0.6) : instant;
            }
            this.speedSamples.set(t.id, new SpeedSample(t.received, now));
          } else {
            t.speedBps = 0;
            this.speedSamples.delete(t.id);
          }
          if (p.status === TaskState.Completed) {
            try {
              const n = await this.files.finish(t.id, t.relativePath, t.expectedBytes >= 0 ? t.expectedBytes : p.total);
              t.received = n;
              t.total = n;
              if (t.provider === 'quark-guest' || t.provider === 'uc-guest') releaseQuark(t.fileId);
              if (t.provider === 'baidu') releaseBaidu(t.fileId);
              t.sourceUrl = '';
              t.fileId = '';
              await this.save(t);
              await this.recordHistory(t, 'completed', n);
              await this.live.notifyFileCompleted(t.relativePath, n);
            } catch (_) {
              t.status = TaskState.Unknown;
              t.error = '下载结束但文件保存未确认，请检查存储；不会覆盖已有文件';
              await this.save(t);
              continue;
            }
            try {
              await this.engine.remove(t.engineId);
              t.engineId = '';
              await this.save(t);
              await this.files.clearTemp(t.id);
            } catch (_) { /* 已完成记录保留 */ }
          } else if (before !== t.status || oldReceived !== t.received || oldTotal !== t.total) {
            await this.save(t);
          }
        } catch (_) {
          if (t.status !== TaskState.Unknown) {
            t.status = TaskState.Unknown;
            t.error = '暂时无法确认系统任务状态，不会重复创建';
            await this.save(t);
          }
        }
      }
      const toStart = nextTasks(this.tasks, this.maxConcurrency).slice(0, 8);
      for (const t of toStart) {
        t.status = TaskState.Preparing;
        await this.save(t);
        try {
          const path = await this.files.prepare(t.id);
          t.engineId = await this.engine.create(t, path);
          await this.save(t);
          await this.engine.start(t.engineId);
          t.status = TaskState.Running;
          await this.save(t);
        } catch (e) {
          const msg = (e as Error).message || '';
          const errCode = (e as Record<string, Object>)['code'];
          // 系统托管任务队列已满（如 13400003/超过系统并发上限）时退回排队等待下一轮补位，不误标失败。
          if (!t.engineId && (errCode === 13400003 || errCode === 21900004 || msg.includes('limit') || msg.includes('queue'))) {
            t.status = TaskState.Pending;
            await this.save(t);
            break;
          }
          t.status = t.engineId ? TaskState.Unknown : TaskState.Failed;
          t.error = (t.provider === 'quark-guest' || t.provider === 'uc-guest' || t.provider === 'baidu')
            ? '网盘取链或下载启动失败：可能需要重新解析、登录或受服务端限制'
            : '创建或启动下载失败，请检查网络及存储';
          await this.save(t);
        }
      }
      await this.live.sync(this.tasks, this.totalSpeedBps());
    } finally { this.locked = false; }
  }

  async toggle(id: string): Promise<void> {
    this.acquire();
    try {
      const t = this.tasks.find((x: DownloadTask) => x.id === id);
      if (!t) return;
      if (t.status === TaskState.Pending) t.status = TaskState.Paused;
      else if (t.status === TaskState.Paused) {
        if (t.engineId) {
          if (nextTasks(this.tasks, this.maxConcurrency).length === 0 && this.tasks.filter((x: DownloadTask) => isLive(x.status) || x.status === TaskState.Unknown).length >= this.maxConcurrency) {
            throw new Error('下载并发已满');
          }
          await this.engine.resume(t.engineId);
          t.status = TaskState.Running;
        } else {
          t.status = TaskState.Pending;
        }
      } else if ((t.status === TaskState.Running || t.status === TaskState.Waiting) && t.engineId) {
        await this.engine.pause(t.engineId);
        t.status = TaskState.Paused;
      } else {
        throw new Error('当前任务不能执行暂停或继续');
      }
      await this.save(t);
      await this.live.sync(this.tasks, this.totalSpeedBps());
    } finally { this.locked = false; }
  }

  async retry(id: string): Promise<void> {
    this.acquire();
    try {
      const t = this.tasks.find((x: DownloadTask) => x.id === id);
      if (!t || t.status !== TaskState.Failed || !t.sourceUrl) throw new Error('该任务不可重试');
      const other = this.tasks.filter((x: DownloadTask) => x.id !== id);
      const spec = new TransferSpec();
      spec.provider = t.provider;
      spec.fileId = t.fileId;
      spec.url = t.sourceUrl;
      spec.path = t.relativePath;
      spec.size = t.expectedBytes;
      const p = await planRecovery([spec], other, this.files);
      if (p.candidates.length !== 1 || p.conflicts.length > 0) throw new Error('目标已存在或由其他任务占用');
      if (t.engineId) { await this.engine.remove(t.engineId); t.engineId = ''; await this.save(t); }
      await this.files.clearTemp(t.id);
      t.status = TaskState.Pending;
      t.received = 0;
      t.total = t.expectedBytes;
      t.error = '';
      await this.save(t);
      await this.live.sync(this.tasks, this.totalSpeedBps());
    } finally { this.locked = false; }
  }

  /** 删除已下载文件（同时移除磁盘文件与任务记录，在下载历史中标记为已删除）。 */
  async deleteCompleted(id: string): Promise<void> {
    this.acquire();
    try {
      const idx = this.tasks.findIndex((x: DownloadTask) => x.id === id);
      if (idx < 0) return;
      const t = this.tasks[idx];
      if (t.status !== TaskState.Completed) throw new Error('仅支持删除已完成的文件');
      await this.files.remove(t.relativePath);
      await this.recordHistory(t, 'deleted', t.total);
      await this.store.deleteTask(t.id);
      this.tasks.splice(idx, 1);
    } finally { this.locked = false; }
  }

  async removeHistory(id: string): Promise<void> {
    this.acquire();
    try {
      await this.store.deleteHistory(id);
      this.historyRows = this.historyRows.filter((h: HistoryEntry) => h.id !== id);
    } finally { this.locked = false; }
  }

  async clearHistory(): Promise<void> {
    this.acquire();
    try {
      await this.store.clearHistory();
      this.historyRows = [];
    } finally { this.locked = false; }
  }

  isCloudSyncReady(): boolean {
    return this.store.isCloudSyncReady();
  }

  cloudSyncHint(): string {
    return this.store.cloudSyncHint();
  }

  private async pushLocalCookiesToStore(unionId: string): Promise<void> {
    if (!unionId) return;
    try {
      const snap = exportAccountSnapshot();
      const existing = await this.store.loadAccountSyncPayload(unionId);
      const localTs = getAccountsUpdatedAt();
      const hasAnyLocal = Object.keys(snap.cookies).length > 0;
      if (!existing && !hasAnyLocal) return;
      if (!existing || localTs > existing.updatedAt) {
        snap.updatedAt = localTs > 0 ? localTs : Date.now();
        const encrypted = await encryptAccountSnapshot(unionId, snap);
        await this.store.saveAccountSyncPayload(unionId, snap.updatedAt, encrypted);
      }
    } catch (_) {
      // 加密同步异常不阻断主流程
    }
  }

  private async pullRemoteCookiesFromStore(unionId: string): Promise<number> {
    if (!unionId) return 0;
    try {
      const row = await this.store.loadAccountSyncPayload(unionId);
      if (!row || !row.payload) return 0;
      const snap = await decryptAccountSnapshot(unionId, row.payload);
      if (!snap || !snap.cookies) return 0;
      return await applyAccountSnapshot(snap);
    } catch (_) {
      return 0;
    }
  }

  /** 将当前平台 Cookie 加密写入云同步表并按需触发端云同步。 */
  async syncAccountCookies(unionId: string, triggerCloudSync: boolean = true): Promise<number> {
    if (!unionId) return 0;
    await this.pushLocalCookiesToStore(unionId);
    if (triggerCloudSync) {
      await this.store.syncHistoryCloud();
    }
    return await this.pullRemoteCookiesFromStore(unionId);
  }

  /** 将下载历史与当前华为账号关联，并与旧版本地同步文件及华为云空间（DISTRIBUTED_CLOUD）进行无损双向合并。 */
  async syncHistoryWithAccount(unionId: string): Promise<HistorySyncReport> {
    if (!unionId) throw new Error('请先登录华为账号');
    this.acquire();
    try {
      // 1. 先把已有未绑定账号的本地历史归属到当前华为账号，并补充已完成任务。
      for (const t of this.tasks) {
        if (t.status === TaskState.Completed && !this.historyRows.some((h: HistoryEntry) => h.id === t.id)) {
          await this.recordHistory(t, 'completed', t.total);
        }
      }
      const merged = new Map<string, HistoryEntry>();
      for (const h of this.historyRows) {
        if (!h.accountId) {
          h.accountId = unionId;
          await this.store.saveHistory(h);
        }
        merged.set(h.id, h);
      }
      // 2. 合并旧版本地同步文件并写入 history 表（确保老用户历史记录 100% 保留并同步上云）。
      const raw = await this.files.readSyncFile(SYNC_FILE);
      if (raw) {
        try {
          const remote = JSON.parse(raw) as SyncPayload;
          if (remote && remote.accountId === unionId && Array.isArray(remote.entries)) {
            for (const item of remote.entries) {
              if (!item || !item.id || !item.relativePath) continue;
              const existing = merged.get(item.id);
              if (!existing || item.finishedAt > existing.finishedAt) {
                item.accountId = unionId;
                merged.set(item.id, item);
                await this.store.saveHistory(item);
              }
            }
          }
        } catch (_) { /* 同步文件损坏时以本地记录重建 */ }
      }

      // 3. 同步加密后的平台 Cookie 并触发华为云空间端云双向同步（SYNC_MODE_TIME_FIRST），再重载最新记录。
      await this.pushLocalCookiesToStore(unionId);
      const cloudRes = await this.store.syncHistoryCloud();
      await this.pullRemoteCookiesFromStore(unionId);
      const freshRows = await this.store.loadHistory();
      for (const item of freshRows) {
        if (!item || !item.id || !item.relativePath) continue;
        if (!item.accountId) {
          item.accountId = unionId;
          await this.store.saveHistory(item);
        }
        const existing = merged.get(item.id);
        if (!existing || item.finishedAt >= existing.finishedAt) {
          merged.set(item.id, item);
        }
      }
      const finalList: HistoryEntry[] = [];
      merged.forEach((v: HistoryEntry) => { finalList.push(v); });
      finalList.sort((a: HistoryEntry, b: HistoryEntry) => b.finishedAt - a.finishedAt);
      this.historyRows = finalList;

      // 4. 更新本地离线备份文件作为兜底。
      const out = new SyncPayload();
      out.accountId = unionId;
      out.updatedAt = Date.now();
      out.entries = finalList.slice(0, 2000);
      await this.files.writeSyncFile(SYNC_FILE, JSON.stringify(out));
      await markHuaweiSynced();

      const report = new HistorySyncReport();
      report.total = finalList.length;
      report.cloudSynced = cloudRes.cloudSynced;
      report.uploaded = cloudRes.uploaded;
      report.downloaded = cloudRes.downloaded;
      report.hint = cloudRes.hint;
      return report;
    } finally { this.locked = false; }
  }

  async export(id: string): Promise<boolean> {
    const t = this.tasks.find((x: DownloadTask) => x.id === id);
    if (!t || t.status !== TaskState.Completed) throw new Error('文件尚未完成');
    return this.files.export(t.relativePath);
  }
}
